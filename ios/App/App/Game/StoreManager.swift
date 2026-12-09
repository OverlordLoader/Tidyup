import Foundation
import Combine
import StoreKit

/// StoreKit 2 purchases. Everything goes through Apple — no external
/// billing, no web links. Works offline for owned entitlements (persisted
/// locally); purchases themselves need a network connection to Apple.
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    // Product IDs — these MUST match the products created in App Store Connect.
    static let removeAdsID = "app.tidyup.game.removeads"               // non-consumable, $4.99
    static let magicPourPackID = "app.tidyup.game.boosters.magicpour5"  // consumable, $0.99

    static let allProductIDs = [removeAdsID, magicPourPackID]

    @Published private(set) var removeAds = false
    @Published private(set) var magicPourCount = 0
    @Published private(set) var products: [Product] = []
    @Published var purchaseInProgress = false
    @Published var lastError: String?
    @Published private(set) var productsLoading = false
    @Published private(set) var productsRequested = false

    private var updateListener: Task<Void, Error>?
    private let defaults: UserDefaults
    private let inventoryFile: URL
    private struct Inventory: Codable {
        var count: Int
        var credited: Set<UInt64> = []
        var revokedEntitlements: Set<UInt64> = []
        var activeEntitlements: Set<UInt64> = []

        init(count: Int) { self.count = count }

        private enum CodingKeys: String, CodingKey { case count, credited, revokedEntitlements, activeEntitlements }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            count = try values.decode(Int.self, forKey: .count)
            credited = try values.decode(Set<UInt64>.self, forKey: .credited)
            revokedEntitlements = try values.decodeIfPresent(Set<UInt64>.self, forKey: .revokedEntitlements) ?? []
            activeEntitlements = try values.decodeIfPresent(Set<UInt64>.self, forKey: .activeEntitlements) ?? []
        }
    }
    private var inventory: Inventory
    private var inventoryReadable = true
    private var entitlementRevision = 0
    private let pendingDeliveryMessage = "Your verified purchase could not be saved. It has not been marked delivered. Check device storage and reopen the app; you do not need to buy it again."

    private enum Keys {
        static let removeAds = "tidyup.store.removeAds"
        static let magicPour = "tidyup.store.magicPour"
        static let inventory = "tidyup.store.inventory.v1"
    }

    init(defaults d: UserDefaults = .standard, listenForTransactions: Bool = true,
         inventoryFile: URL? = nil) {
        defaults = d
        let file = inventoryFile ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TidyUp/inventory-v1.json")
        self.inventoryFile = file
        let exists = FileManager.default.fileExists(atPath: file.path)
        let data = exists ? (try? Data(contentsOf: file)) : d.data(forKey: Keys.inventory)
        if exists || data != nil {
            if let data, let saved = try? JSONDecoder().decode(Inventory.self, from: data), saved.count >= 0 {
                inventory = saved
            } else {
                inventory = Inventory(count: 0)
                inventoryReadable = false
            }
        } else {
            inventory = Inventory(count: max(0, d.integer(forKey: Keys.magicPour)))
        }
        removeAds = d.bool(forKey: Keys.removeAds)
        magicPourCount = inventory.count
        guard listenForTransactions else { return }
        // Listen for transactions that complete outside the app
        // (e.g. approved on another device, Ask to Buy, refunds).
        updateListener = Task.detached { [weak self] in
            for await result in Transaction.updates {
                await self?.handleUpdate(result)
            }
        }
        Task { [weak self] in
            // A purchase interrupted before finish must be delivered on relaunch.
            for await result in Transaction.unfinished {
                await self?.handleUpdate(result)
            }
        }
        // Entitlement reconciliation must not wait for unfinished delivery.
        Task { [weak self] in await self?.refreshEntitlements() }
    }

    // MARK: - Products

    @MainActor
    func requestProducts() async {
        guard !productsLoading else { return }
        productsLoading = true
        defer { productsLoading = false; productsRequested = true }
        do {
            products = try await Product.products(for: Self.allProductIDs)
            lastError = products.isEmpty ? "The store is unavailable right now. You can keep playing and retry later." : nil
        } catch {
            lastError = "Couldn't load store products. Check your connection and try again."
        }
    }

    func product(for id: String) -> Product? {
        products.first { $0.id == id }
    }

    var removeAdsProduct: Product? { product(for: Self.removeAdsID) }
    var magicPourPackProduct: Product? { product(for: Self.magicPourPackID) }

    // MARK: - Purchase

    @MainActor
    func purchase(_ product: Product) async {
        guard !purchaseInProgress else { return }
        purchaseInProgress = true
        defer { purchaseInProgress = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                try await handleVerified(verification)
                lastError = nil
            case .userCancelled, .pending:
                break // no error to show; pending resolves via Transaction.updates
            @unknown default:
                break
            }
        } catch StoreError.persistenceUnavailable {
            lastError = pendingDeliveryMessage
        } catch {
            lastError = "Purchase failed. Please try again."
        }
    }

    @MainActor
    func restorePurchases() async {
        guard !purchaseInProgress else { return }
        purchaseInProgress = true
        defer { purchaseInProgress = false }
        do {
            try await AppStore.sync()
            guard await refreshEntitlements() else { return }
            lastError = removeAds ? "Remove Ads restored." : "No Remove Ads purchase was found for this Apple account. Consumable boosters cannot be restored."
        } catch {
            lastError = "Couldn't reach the App Store. Check your connection and try again."
        }
    }

    // MARK: - Boosters

    /// Preserve an earned ad reward even if the board is busy or has no safe
    /// completion. The normal authorization path spends it only on success.
    @MainActor
    @discardableResult
    func grantRewardedBooster() -> Bool { addBooster() }

    /// Grant one booster earned by play (e.g. a level-up reward). Same
    /// persistence as an ad reward; never a purchase.
    @MainActor
    @discardableResult
    func grantEarnedBooster() -> Bool { addBooster() }

    private func addBooster() -> Bool {
        var next = inventory
        next.count += 1
        do { try persistInventory(next); return true }
        catch { lastError = "Your booster balance could not be saved. Please free some storage and try again."; return false }
    }

    /// Consumes one owned Magic Pour booster. Returns false if none owned.
    @MainActor
    func consumeBooster() -> Bool {
        guard inventoryReadable, inventory.count > 0 else { return false }
        var next = inventory
        next.count -= 1
        do { try persistInventory(next); return true }
        catch { lastError = "Your booster balance could not be saved. No booster was spent."; return false }
    }

    private func persistInventory(_ next: Inventory) throws {
        // Balance and delivered IDs are one record: a replay cannot separate
        // the credited transaction from its balance, including after relaunch.
        guard inventoryReadable else { throw StoreError.persistenceUnavailable }
        let data = try JSONEncoder().encode(next)
        do {
            try FileManager.default.createDirectory(at: inventoryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Atomic replacement completes before StoreKit.finish; UserDefaults
            // can defer its disk flush until after the transaction is finished.
            try data.write(to: inventoryFile, options: .atomic)
        } catch {
            throw StoreError.persistenceUnavailable
        }
        inventory = next
        magicPourCount = inventory.count
    }

    // MARK: - Verification & entitlements

    private func handleUpdate(_ result: VerificationResult<Transaction>) async {
        do {
            try await handleVerified(result)
        } catch StoreError.persistenceUnavailable {
            lastError = pendingDeliveryMessage
        } catch {
            // Unverified transactions are ignored — never grant on them.
        }
    }

    private func handleVerified(_ verification: VerificationResult<Transaction>) async throws {
        switch verification {
        case .verified(let transaction):
            try applyVerifiedTransaction(id: transaction.id, productID: transaction.productID,
                                         revoked: transaction.revocationDate != nil)
            await transaction.finish()
        case .unverified:
            throw StoreError.failedVerification
        }
    }

    @MainActor
    func applyVerifiedTransaction(id: UInt64, productID: String, revoked: Bool) throws {
        switch productID {
        case Self.removeAdsID:
            var next = inventory
            if revoked { next.revokedEntitlements.insert(id) }
            if next.revokedEntitlements.contains(id) { next.activeEntitlements.remove(id) }
            else { next.activeEntitlements.insert(id) }
            try persistInventory(next)
            entitlementRevision += 1
            removeAds = !inventory.activeEntitlements.isEmpty
            defaults.set(removeAds, forKey: Keys.removeAds)
        case Self.magicPourPackID:
            guard inventoryReadable else { throw StoreError.persistenceUnavailable }
            // A refund is never a new delivery. Retain its ID so a stale replay
            // cannot grant it later; do not remove legitimately earned rewards.
            var next = inventory
            guard next.credited.insert(id).inserted else { return }
            if !revoked { next.count += 5 }
            try persistInventory(next)
        default:
            break
        }
    }

    /// Re-reads current entitlements (covers restores and refunds).
    /// Revoked remove-ads (refund) clears the flag so ads return.
    @discardableResult
    func refreshEntitlements() async -> Bool {
        let revision = entitlementRevision
        var active: Set<UInt64> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.removeAdsID,
               transaction.revocationDate == nil,
               !inventory.revokedEntitlements.contains(transaction.id) {
                active.insert(transaction.id)
            }
        }
        // A transaction delivered while Apple was enumerating is fresher than
        // this snapshot. Never replace it with a pre-delivery snapshot.
        guard entitlementRevision == revision else { return true }
        do {
            try reconcileEntitlements(active)
            return true
        } catch {
            lastError = "Your purchases could not be saved. Please free some storage and restore purchases again."
            return false
        }
    }

    func reconcileEntitlements(_ active: Set<UInt64>) throws {
        var next = inventory
        next.activeEntitlements = active.subtracting(next.revokedEntitlements)
        try persistInventory(next)
        entitlementRevision += 1
        removeAds = !next.activeEntitlements.isEmpty
        defaults.set(removeAds, forKey: Keys.removeAds)
    }
}

enum StoreError: Error {
    case failedVerification
    case persistenceUnavailable
}
