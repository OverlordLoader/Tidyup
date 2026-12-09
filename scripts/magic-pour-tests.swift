import Foundation

func board(_ rows: [[Int]]) -> [TubeState] { rows.map { TubeState(segments: $0) } }
func histogram(_ tubes: [TubeState]) -> [Int: Int] {
    tubes.flatMap(\.segments).reduce(into: [:]) { $0[$1, default: 0] += 1 }
}
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}

// Only audio/haptics are isolated. Rules, engine, local progress and verified
// transaction delivery compile from production. No real StoreKit purchase or
// Google ad is performed; those remain sandbox/device acceptance requirements.
enum TestSound { case click, complete }
final class SoundManager {
    static let shared = SoundManager()
    func play(_ sound: TestSound) {}
}
enum Haptics { static func tap() {}; static func complete() {} }

@main struct MagicPourTests {
    @MainActor static func main() throws {
        let suite = "tidyup.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let ledgerFile = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".ai/tmp/magic-pour/\(suite).json")
        defer { try? FileManager.default.removeItem(at: ledgerFile) }
        let progress = ProgressStore(defaults: defaults)
        let fixture = board([[0, 0, 1, 1], [1, 1, 0, 0], []])
        let original = fixture
        check(magicPourSolution(fixture, nodeLimit: 0) == nil, "Zero budget must fail closed")
        check(magicPourSolution(fixture, depthLimit: 0) == nil, "Zero depth must fail closed")
        check(magicPourResult(board([[0, 1], []])) == nil, "Malformed color totals rejected")
        check(magicPourResult(board([[0, 0, 0, 0], []])) == nil, "Solved board is no-op")
        check(magicPourResult(board([[0, 1, 0, 1], [1, 0, 1, 0]])) == nil,
              "Full blocked board is no-op")
        var certified = 0
        var unavailable = 0
        let started = Date()
        for index in 0..<LevelGenerator.totalLevels {
            let tubes = LevelGenerator.generate(index: index).tubes
            check(tubes == LevelGenerator.generate(index: index).tubes, "Deterministic deal")
            check(!isSolved(tubes) && !tubes.contains(where: { $0.isComplete }), "No pre-solved level")
            for size in [CGSize(width: 320, height: 480), CGSize(width: 375, height: 667),
                         CGSize(width: 430, height: 850), CGSize(width: 1024, height: 768)] {
                let layout = BoardLayout(size: size, count: tubes.count)
                for position in layout.positions {
                    check(position.x - layout.width / 2 >= 19.9, "Left tube fits")
                    check(position.x + layout.width / 2 <= size.width - 19.9, "Right tube fits")
                    check(position.y >= 119.9, "Tube clears controls")
                    check(position.y + layout.segmentHeight * 4 + 30 <= size.height - 119.9,
                          "Tube clears HUD")
                }
                for pair in zip(layout.positions, layout.positions.dropFirst()) where pair.0.y == pair.1.y {
                    check(pair.1.x - pair.0.x >= 47.9, "Accessible touch targets do not overlap")
                }
            }
            guard let solution = magicPourSolution(tubes) else {
                unavailable += 1
                check(index >= 5, "Tutorial booster unexpectedly unavailable")
                continue
            }
            var replay = tubes
            var firstCompletion: [TubeState]?
            for move in solution {
                check(legalPour(tubes: replay, from: move.from, to: move.to) == move,
                      "Solution must use actual legal pours")
                applyPour(tubes: &replay, move: move)
                check(histogram(replay) == histogram(tubes), "Every step conserves each color")
                check(replay.allSatisfy { $0.segments.count <= tubeCapacity }, "No overflow")
                if firstCompletion == nil && replay[move.to].isComplete { firstCompletion = replay }
            }
            check(isSolved(replay), "Witness must end solved")
            check(magicPourResult(tubes) == firstCompletion, "Booster stops at first completion")
            certified += 1
            // Execute the witness through the actual input API, not just rules.
            progress.clearRun(level: index)
            let playing = GameEngine(levelIndex: index, progress: progress)
            for move in solution {
                playing.tapTube(move.from)
                playing.tapTube(move.to)
                playing.setBusy(false) // Only the animation clock is isolated.
            }
            check(playing.won, "Every certified witness wins through real input")
            check(progress.loadRun(level: index) == nil, "Win clears unfinished run")
            check(progress.stars(for: index) >= 1, "Win persists stars")
            playing.celebrationFinished()
            check(playing.showWinOverlay, "Celebration reveals win controls")
            playing.restart()
            check(!playing.won && !playing.showWinOverlay && playing.moves == 0,
                  "Replay resets win and move state")
        }
        check(fixture == original, "Planning must not mutate input")
        // The original overwrite bug would fail these assertions on a mixed tube.
        guard let result = magicPourResult(fixture) else { preconditionFailure("Known solvable fixture") }
        check(histogram(result) == histogram(fixture), "Regression: no invented/destroyed colors")
        check(result != fixture, "Success cannot be a no-op")

        let engine = GameEngine(levelIndex: 0, progress: progress)
        let before = engine.tubes
        var inventory = 2
        var charges = 0
        func charge() -> Bool {
            charges += 1
            guard inventory > 0 else { return false }
            inventory -= 1
            return true
        }
        engine.setBusy(true)
        check(!engine.magicPour(authorize: charge), "Busy board rejects booster")
        check(charges == 0 && inventory == 2, "Busy board must not debit")
        engine.setBusy(false)
        check(!engine.magicPour(authorize: { false }), "No inventory must reject")
        check(engine.tubes == before && engine.moves == 0, "Failed debit leaves board/history alone")
        check(engine.magicPour(authorize: charge), "Tutorial booster must succeed")
        check(inventory == 1 && charges == 1 && engine.moves == 1, "Exactly one debit/move")
        check(histogram(engine.tubes) == histogram(before), "Engine conserves liquid")
        engine.setBusy(false)
        engine.undo()
        check(engine.tubes == before && engine.moves == 0, "Undo restores exact board and moves")
        check(inventory == 1, "Undo must not recreate a consumed booster")
        check(engine.magicPour(authorize: charge), "Second use after undo is charged again")
        check(inventory == 0 && charges == 2, "No inventory duplication")
        let resumed = GameEngine(levelIndex: 0, progress: ProgressStore(defaults: defaults))
        check(resumed.tubes == engine.tubes && resumed.moves == engine.moves, "Relaunch restores board/moves")
        resumed.undo()
        check(resumed.tubes == before && resumed.moves == 0, "Relaunch preserves Undo")
        check(inventory == 0, "Relaunch/undo never refunds booster inventory")
        resumed.restart()
        check(progress.loadRun(level: 0) == nil, "Restart clears saved run")
        let corrupt = SavedRun(current: TurnSnapshot(tubes: board([[99]]), moves: 7), history: [])
        progress.saveRun(level: 0, run: corrupt)
        let badSave = defaults.data(forKey: "tidyup.run.0")
        check(GameEngine(levelIndex: 0, progress: progress).tubes == before, "Invalid save resets safely")
        let recoveryKeys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("tidyup.run.recovery.0.") }
        check(recoveryKeys.contains { defaults.data(forKey: $0) == badSave }, "Invalid save bytes are preserved")
        check(progress.recoveryNotice != nil, "Recovery is explained to the player")

        // Package A economy (MATCH 9 + 16): first win pays 20 coins + 5
        // streak bonus (streak 1) + 100 XP, which levels 1 -> 2 and pays
        // 50 coins + 1 booster. Total after one first win: 75 coins, 0 gems.
        let meta = MetaStore(defaults: defaults)
        let first = meta.recordWin(levelIndex: 0, isFirstWin: true, stars: 3)
        check(first.baseCoins == 20 && first.streakBonus == 5 && first.xp == 100,
              "First win pays 20 coins + 5 streak bonus + 100 XP")
        check(first.leveledUp && first.newLevel == 2 && first.levelUpCoins == 50
              && first.gems == 0 && first.boosterDue,
              "First win levels up to 2: +50 coins, +1 booster, no gems yet")
        check(first.coins == 75 && meta.coins == 75 && meta.gems == 0
              && meta.playerLevel == 2 && meta.currentWinStreak == 1
              && meta.bestWinStreak == 1 && meta.dailyStreak == 1,
              "Meta balances after first win")
        check(meta.xpIntoLevel == 0 && meta.xpNeededForNextLevel == 200,
              "Level 2 needs 200 XP to reach level 3")
        let replay = meta.recordWin(levelIndex: 0, isFirstWin: false, stars: 2)
        check(replay.baseCoins == 5 && replay.streakBonus == 10 && replay.xp == 0
              && !replay.leveledUp && !replay.boosterDue,
              "Replay win pays 5 coins + 10 streak bonus, no XP, no level-up")
        check(meta.coins == 90 && meta.currentWinStreak == 2, "Replay banks streak 2")
        meta.endStreak()
        check(meta.currentWinStreak == 0 && meta.bestWinStreak == 2,
              "Ending the streak keeps the best streak")
        check(!meta.spendCoins(100, sink: .boosterPack) && meta.coins == 90,
              "Cannot spend more coins than owned")
        check(meta.spendCoins(50, sink: .boosterPack) && meta.coins == 40,
              "Affordable coin spend debits the balance")
        check(!meta.spendGems(1, sink: .bottleStyle) && meta.gems == 0,
              "Cannot spend gems that were never earned")
        // Ten first wins total 1000 XP: level 5, reached on the 10th win,
        // which is a 5th-level level-up and pays 5 gems.
        let gemSuite = "tidyup.tests.gems.\(UUID().uuidString)"
        let gemDefaults = UserDefaults(suiteName: gemSuite)!
        defer { gemDefaults.removePersistentDomain(forName: gemSuite) }
        let gemMeta = MetaStore(defaults: gemDefaults)
        var tenth: WinReward?
        for i in 0..<10 { tenth = gemMeta.recordWin(levelIndex: i, isFirstWin: true, stars: 3) }
        check(gemMeta.playerLevel == 5 && gemMeta.totalXP == 1000, "Ten first wins reach level 5")
        check(tenth?.leveledUp == true && tenth?.newLevel == 5 && tenth?.gems == 5
              && gemMeta.gems == 5, "Level 5 level-up pays 5 gems")
        check(MetaStore.xpForFirstWin(isBoss: true) == 200
              && MetaStore.xpForFirstWin(isHard: true) == 150,
              "Hard/boss XP table is ready for Package D")
        // A win through the real engine records the same reward. Use an
        // isolated progress store so level 0 is genuinely a first win.
        let engineSuite = "tidyup.tests.engine.\(UUID().uuidString)"
        let engineDefaults = UserDefaults(suiteName: engineSuite)!
        defer { engineDefaults.removePersistentDomain(forName: engineSuite) }
        let engineProgress = ProgressStore(defaults: engineDefaults)
        let engineMeta = MetaStore(defaults: engineDefaults)
        let winning = GameEngine(levelIndex: 0, progress: engineProgress, meta: engineMeta)
        guard let witness = magicPourSolution(LevelGenerator.generate(index: 0).tubes)
        else { preconditionFailure("Level 0 must have a certified solution") }
        for move in witness {
            winning.tapTube(move.from)
            winning.tapTube(move.to)
            winning.setBusy(false)
        }
        check(winning.won && winning.lastReward != nil, "Engine win produces a reward")
        check(winning.lastReward?.xp == 100 && winning.lastReward?.coins == 75,
              "Engine first win pays 100 XP and 75 coins (20 + 5 streak + 50 level-up)")

        let store = StoreManager(defaults: defaults, listenForTransactions: false, inventoryFile: ledgerFile)
        try store.applyVerifiedTransaction(id: 1, productID: StoreManager.magicPourPackID, revoked: false)
        try store.applyVerifiedTransaction(id: 1, productID: StoreManager.magicPourPackID, revoked: false)
        check(store.magicPourCount == 5, "Duplicate verified delivery grants only once")
        check(store.consumeBooster(), "Owned booster can be consumed")
        let restoredStore = StoreManager(defaults: defaults, listenForTransactions: false, inventoryFile: ledgerFile)
        try restoredStore.applyVerifiedTransaction(id: 1, productID: StoreManager.magicPourPackID, revoked: false)
        check(restoredStore.magicPourCount == 4, "Transaction replay after relaunch cannot refill spent boosts")
        try restoredStore.applyVerifiedTransaction(id: 2, productID: StoreManager.magicPourPackID, revoked: true)
        try restoredStore.applyVerifiedTransaction(id: 2, productID: StoreManager.magicPourPackID, revoked: false)
        check(restoredStore.magicPourCount == 4, "Revoked and stale replay never grant inventory")
        try restoredStore.applyVerifiedTransaction(id: 3, productID: StoreManager.removeAdsID, revoked: false)
        check(restoredStore.removeAds, "Verified remove-ads grants entitlement")
        try restoredStore.applyVerifiedTransaction(id: 3, productID: StoreManager.removeAdsID, revoked: true)
        check(!restoredStore.removeAds, "Refund clears entitlement immediately")
        try restoredStore.applyVerifiedTransaction(id: 3, productID: StoreManager.removeAdsID, revoked: false)
        check(!restoredStore.removeAds, "Stale replay cannot re-grant a refunded entitlement")
        try restoredStore.applyVerifiedTransaction(id: 30, productID: StoreManager.removeAdsID, revoked: false)
        try restoredStore.applyVerifiedTransaction(id: 3, productID: StoreManager.removeAdsID, revoked: true)
        check(restoredStore.removeAds, "Old refund cannot revoke a later repurchase")
        let repurchasedStore = StoreManager(defaults: defaults, listenForTransactions: false, inventoryFile: ledgerFile)
        try repurchasedStore.applyVerifiedTransaction(id: 3, productID: StoreManager.removeAdsID, revoked: false)
        check(repurchasedStore.removeAds, "Stale replay after relaunch preserves later purchase")
        try repurchasedStore.reconcileEntitlements([3, 30])
        check(repurchasedStore.removeAds, "Snapshot retains valid repurchase and filters old refund")
        try repurchasedStore.applyVerifiedTransaction(id: 30, productID: StoreManager.removeAdsID, revoked: true)
        try repurchasedStore.reconcileEntitlements([3, 30])
        check(!repurchasedStore.removeAds, "Stale snapshot cannot restore refunded purchases")
        restoredStore.grantRewardedBooster()
        let rewardStore = StoreManager(defaults: defaults, listenForTransactions: false, inventoryFile: ledgerFile)
        check(rewardStore.magicPourCount == 5, "Earned reward persists independently of board")
        engine.setBusy(true)
        check(!engine.magicPour(authorize: { rewardStore.consumeBooster() }), "Busy board retains earned reward")
        check(rewardStore.magicPourCount == 5, "Unavailable application does not spend reward")
        while rewardStore.consumeBooster() {}
        check(rewardStore.magicPourCount == 0 && !rewardStore.consumeBooster(), "Inventory never negative")
        let unwritableStore = StoreManager(defaults: defaults, listenForTransactions: false,
                                            inventoryFile: ledgerFile.appendingPathComponent("not-a-directory.json"))
        do {
            try unwritableStore.applyVerifiedTransaction(id: 99, productID: StoreManager.magicPourPackID, revoked: false)
            preconditionFailure("Failed persistence must not acknowledge a paid delivery")
        } catch StoreError.persistenceUnavailable {}
        check(unwritableStore.magicPourCount == 0, "Failed file replacement does not publish a grant")
        try Data("invalid".utf8).write(to: ledgerFile, options: .atomic)
        let corruptStore = StoreManager(defaults: defaults, listenForTransactions: false, inventoryFile: ledgerFile)
        do {
            try corruptStore.applyVerifiedTransaction(id: 4, productID: StoreManager.magicPourPackID, revoked: false)
            preconditionFailure("Corrupt ledger must fail closed without finishing delivery")
        } catch StoreError.persistenceUnavailable {}
        check(!corruptStore.consumeBooster(), "Corrupt ledger cannot spend")
        print("PASS: rules + engine + undo/debit; certified \(certified) generated boards; \(unavailable) bounded no-ops; \(Date().timeIntervalSince(started)) seconds")
        print("PASS: persisted runs, replay/restart/win, narrow/wide layouts, idempotent transactions, refunds and earned rewards")
    }
}
