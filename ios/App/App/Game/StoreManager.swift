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

    /// Purchases kill switch (Henry's standing rule: purchases stay
    /// disabled). Enforced HERE, in code — not by the products merely
    /// not existing in App Store Connect. Every purchase/restore path
    /// checks this first; flipping it is a deliberate, reviewed act.
    static let purchasesEnabled = false

    @Published private(set) var removeAds = false
    @Published private(set) var magicPourCount = 0
    /// Stock counts for the unified booster set (MATCH 7). Magic Pour keeps
    /// its own `count` field (and `magicPourCount` mirror) so every existing
    /// transaction/replay assertion still holds; the other four kinds live
    /// in `counts`, in the SAME atomic file record as the Magic Pour balance
    /// — one write covers the whole inventory.
    @Published private(set) var undoCount = 0
    @Published private(set) var hintCount = 0
    @Published private(set) var shuffleCount = 0
    @Published private(set) var extraBottleCount = 0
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
        /// Stock per booster kind (rawValue keys), except Magic Pour, which
        /// keeps the top-level `count` field. Defaulted so inventories
        /// written before Package C decode as empty.
        var counts: [String: Int] = [:]
        var credited: Set<UInt64> = []
        var revokedEntitlements: Set<UInt64> = []
        var activeEntitlements: Set<UInt64> = []

        init(count: Int) { self.count = count }

        private enum CodingKeys: String, CodingKey { case count, counts, credited, revokedEntitlements, activeEntitlements }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            count = try values.decode(Int.self, forKey: .count)
            counts = try values.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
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
        /// Set once the free starter stock has been granted (Package C).
        /// A launch-arg override (`-tidyup.store.undo N` etc.) seeds a kind
        /// before the grant, the same way `-tidyup.store.magicPour` already did.
        static let starterGranted = "tidyup.store.starterGranted"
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
            var fresh = Inventory(count: max(0, d.integer(forKey: Keys.magicPour)))
            // Launch-arg seeds (`-tidyup.store.undo N`, …) mirror Magic
            // Pour's `-tidyup.store.magicPour N` for the UI tests.
            for kind in BoosterKind.allCases where kind != .magicPour {
                let key = "tidyup.store.\(kind.rawValue)"
                if d.object(forKey: key) != nil {
                    fresh.counts[kind.rawValue] = max(0, d.integer(forKey: key))
                }
            }
            inventory = fresh
        }
        removeAds = d.bool(forKey: Keys.removeAds)
        magicPourCount = inventory.count
        undoCount = inventory.counts[BoosterKind.undo.rawValue] ?? 0
        hintCount = inventory.counts[BoosterKind.hint.rawValue] ?? 0
        shuffleCount = inventory.counts[BoosterKind.shuffle.rawValue] ?? 0
        extraBottleCount = inventory.counts[BoosterKind.extraBottle.rawValue] ?? 0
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
        // Purchases disabled: never fetch, never surface a store
        // error for a store that is off on purpose (r2 review D2).
        guard Self.purchasesEnabled else { productsRequested = true; return }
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
        guard Self.purchasesEnabled, !purchaseInProgress else { return }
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
        guard Self.purchasesEnabled, !purchaseInProgress else { return }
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

    /// Current stock of one kind, for the booster panel and the shop.
    func count(for kind: BoosterKind) -> Int {
        switch kind {
        case .magicPour: return magicPourCount
        case .undo: return undoCount
        case .hint: return hintCount
        case .shuffle: return shuffleCount
        case .extraBottle: return extraBottleCount
        }
    }

    /// Free starter stock, granted once on first launch (Package C). A kind
    /// already above its starter amount (e.g. seeded by a launch argument)
    /// is never reduced. Idempotent: a crash between the inventory write
    /// and the flag write re-grants nothing, because every kind is already
    /// at or above its starter amount. Never called by the unit tests, so
    /// their stores keep a zero start.
    @MainActor
    func grantStarterStockIfNeeded() {
        guard !defaults.bool(forKey: Keys.starterGranted) else { return }
        var next = inventory
        for kind in BoosterKind.allCases {
            let current = kind == .magicPour ? next.count : (next.counts[kind.rawValue] ?? 0)
            let target = max(current, kind.starterStock)
            if kind == .magicPour { next.count = target }
            else { next.counts[kind.rawValue] = target }
        }
        do {
            try persistInventory(next)
            defaults.set(true, forKey: Keys.starterGranted)
        } catch {
            lastError = "Your starter boosters could not be saved. Please free some storage and reopen the app."
        }
    }

    /// Grant boosters of one kind (earned by play, a coin pack, or a rewarded
    /// ad). Same atomic persistence as a Magic Pour grant.
    @MainActor
    @discardableResult
    func grantBooster(_ kind: BoosterKind, count: Int = 1) -> Bool {
        guard count > 0 else { return false }
        var next = inventory
        if kind == .magicPour { next.count += count }
        else { next.counts[kind.rawValue, default: 0] += count }
        do { try persistInventory(next); return true }
        catch { lastError = "Your booster balance could not be saved. Please free some storage and try again."; return false }
    }

    /// Consume one booster of a kind. Returns false (spending nothing) when
    /// none is owned or the ledger is unreadable — the caller must not apply
    /// the booster then. Magic Pour keeps its existing entry point below.
    @MainActor
    func consumeBooster(_ kind: BoosterKind) -> Bool {
        guard kind != .magicPour else { return consumeBooster() }
        guard inventoryReadable, (inventory.counts[kind.rawValue] ?? 0) > 0 else { return false }
        var next = inventory
        next.counts[kind.rawValue, default: 0] -= 1
        do { try persistInventory(next); return true }
        catch { lastError = "Your booster balance could not be saved. No booster was spent."; return false }
    }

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
        undoCount = inventory.counts[BoosterKind.undo.rawValue] ?? 0
        hintCount = inventory.counts[BoosterKind.hint.rawValue] ?? 0
        shuffleCount = inventory.counts[BoosterKind.shuffle.rawValue] ?? 0
        extraBottleCount = inventory.counts[BoosterKind.extraBottle.rawValue] ?? 0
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
