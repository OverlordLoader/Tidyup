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
    private struct Inventory: Codable {
        var count: Int
        var credited: Set<UInt64> = []
    }
    private var inventory: Inventory
    private var inventoryReadable = true

    private enum Keys {
        static let removeAds = "tidyup.store.removeAds"
        static let magicPour = "tidyup.store.magicPour"
        static let inventory = "tidyup.store.inventory.v1"
    }

    init(defaults d: UserDefaults = .standard, listenForTransactions: Bool = true) {
        defaults = d
        if let data = d.data(forKey: Keys.inventory) {
            if let saved = try? JSONDecoder().decode(Inventory.self, from: data), saved.count >= 0 {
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
            await self?.refreshEntitlements()
        }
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
            await refreshEntitlements()
            lastError = removeAds ? "Remove Ads restored." : "No Remove Ads purchase was found for this Apple account. Consumable boosters cannot be restored."
        } catch {
            lastError = "Couldn't reach the App Store. Check your connection and try again."
        }
    }

    // MARK: - Boosters

    /// Preserve an earned ad reward even if the board is busy or has no safe
    /// completion. The normal authorization path spends it only on success.
    @MainActor
    func grantRewardedBooster() {
        guard inventoryReadable else { lastError = "Your booster balance could not be read. Please contact support before purchasing more."; return }
        inventory.count += 1
        persistInventory()
    }

    /// Consumes one owned Magic Pour booster. Returns false if none owned.
    @MainActor
    func consumeBooster() -> Bool {
        guard inventoryReadable, inventory.count > 0 else { return false }
        inventory.count -= 1
        persistInventory()
        return true
    }

    private func persistInventory() {
        // Balance and delivered IDs are one record: a replay cannot separate
        // the credited transaction from its balance, including after relaunch.
        guard let data = try? JSONEncoder().encode(inventory) else { return }
        defaults.set(data, forKey: Keys.inventory)
        magicPourCount = inventory.count
    }

    // MARK: - Verification & entitlements

    private func handleUpdate(_ result: VerificationResult<Transaction>) async {
        do {
            try await handleVerified(result)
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
            removeAds = !revoked
            defaults.set(removeAds, forKey: Keys.removeAds)
        case Self.magicPourPackID:
            guard inventoryReadable else { throw StoreError.persistenceUnavailable }
            // A refund is never a new delivery. Retain its ID so a stale replay
            // cannot grant it later; do not remove legitimately earned rewards.
            guard inventory.credited.insert(id).inserted else { return }
            if !revoked { inventory.count += 5 }
            persistInventory()
        default:
            break
        }
    }

    /// Re-reads current entitlements (covers restores and refunds).
    /// Revoked remove-ads (refund) clears the flag so ads return.
    func refreshEntitlements() async {
        var entitled = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.removeAdsID,
               transaction.revocationDate == nil {
                entitled = true
            }
        }
        let changed = await MainActor.run { () -> Bool in
            let changed = (self.removeAds != entitled)
            self.removeAds = entitled
            self.defaults.set(entitled, forKey: Keys.removeAds)
            return changed
        }
        _ = changed
    }
}

enum StoreError: Error {
    case failedVerification
    case persistenceUnavailable
}
