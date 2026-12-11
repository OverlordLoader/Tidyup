import Foundation

func board(_ rows: [[Int]]) -> [TubeState] { rows.map { TubeState(segments: $0) } }
func histogram(_ tubes: [TubeState]) -> [Int: Int] {
    tubes.flatMap(\.segments).reduce(into: [:]) { $0[$1, default: 0] += 1 }
}
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() {
        FileHandle.standardError.write(Data("CHECK FAILED: \(message)\n".utf8))
        preconditionFailure(message)
    }
}

/// Find a short legal pour sequence from a level board to a board with no
/// solution within the engine's dead-end budget — and rescuable by one
/// extra empty tube. BFS over distinct boards; the search is the test's
/// own witness hunt, not production logic. Capped so a board that never
/// dead-ends cannot hang the suite.
func deadEndWitness(from start: [TubeState], maxDepth: Int = 6) -> (path: [PourMove], board: [TubeState])? {
    var seen: Set<[[Int]]> = [start.map(\.segments)]
    var queue: [(board: [TubeState], path: [PourMove])] = [(start, [])]
    var head = 0
    while head < queue.count, queue.count < 20_000 {
        let (board, path) = queue[head]; head += 1
        if !path.isEmpty,
           magicPourSolution(board, nodeLimit: GameEngine.deadEndNodeLimit) == nil {
            var rescued = board
            rescued.append(TubeState(segments: []))
            if magicPourSolution(rescued, nodeLimit: GameEngine.deadEndNodeLimit) != nil {
                return (path, board)
            }
        }
        guard path.count < maxDepth else { continue }
        for from in board.indices {
            for to in board.indices {
                guard let move = legalPour(tubes: board, from: from, to: to) else { continue }
                var next = board
                applyPour(tubes: &next, move: move)
                let key = next.map(\.segments)
                guard seen.insert(key).inserted else { continue }
                queue.append((next, path + [move]))
            }
        }
    }
    return nil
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
        engine.flushDeadEndCheck() // warm the Magic Pour cache (tap path is cache-only)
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
        // Magic Pour tap latch (r5 review N1): a tap while the
        // plan search is still running must not silently no-op —
        // it applies and debits when the search lands, and a
        // no-plan verdict answers through the completion.
        engine.setBusy(false)
        engine.undo() // back to the fresh board
        // Pour once so the plan cache is genuinely stale (undo
        // alone returns to the cached board and applies warm).
        guard let latchMove = magicPourSolution(engine.tubes)?.first else {
            preconditionFailure("Level 0 must have a certified solution")
        }
        engine.tapTube(latchMove.from)
        engine.tapTube(latchMove.to)
        engine.setBusy(false)
        var latchCharges = 0
        var latchResult: Bool?
        engine.requestMagicPour(authorize: { latchCharges += 1; return true }) {
            latchResult = $0
        }
        check(engine.magicTapPending && latchCharges == 0 && latchResult == nil,
              "Magic Pour tap latches while the search runs, no debit yet")
        engine.flushDeadEndCheck()
        check(latchResult == true && latchCharges == 1 && !engine.magicTapPending,
              "Latched Magic Pour applies and debits once on landing")
        engine.setBusy(false)
        engine.undo() // undo the latched pour
        engine.undo() // undo the setup pour: fresh board again
        engine.flushDeadEndCheck() // warm cache for the fresh board
        var warmResult: Bool?
        engine.requestMagicPour(authorize: { latchCharges += 1; return true }) {
            warmResult = $0
        }
        check(warmResult == true && latchCharges == 2,
              "Warm-cache Magic Pour applies at once")
        engine.setBusy(false)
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

        // Package C (MATCH 7, 8, 20; verify MATCH 2).

        // MATCH 20: 10 colors, 10 distinct names, 10 distinct symbols.
        check(ColorCatalog.names.count == 10 && Set(ColorCatalog.names).count == 10,
              "10 distinct color names")
        check(ColorSymbol.allCases.count == 10, "10 color symbols")
        check(Set((0..<10).map(ColorCatalog.symbol(for:))).count == 10,
              "Each color maps to a distinct symbol")
        check((0..<10).map(ColorCatalog.name(for:)) == ["Cherry", "Tangerine", "Lemon", "Lime", "Mint",
                                                        "Sky", "Blueberry", "Grape", "Bubblegum", "Lagoon"],
              "Color names are the shipped ten")

        // MATCH 2 (VERIFY, do not rebuild): star thresholds vs solver par.
        check(starsForMoves(10, par: 10) == 3 && starsForMoves(11, par: 10) == 2
              && starsForMoves(16, par: 10) == 2 && starsForMoves(17, par: 10) == 1,
              "Par 10: 3 at par, 2 up to 1.6x par, 1 beyond")
        check(starsForMoves(5, par: 5) == 3 && starsForMoves(8, par: 5) == 2
              && starsForMoves(9, par: 5) == 1, "Par 5: 3/2/1 thresholds")
        check(starsForMoves(0, par: 12) == 3, "Fewer moves than par still earns 3 stars")
        let starSuite = "tidyup.tests.stars.\(UUID().uuidString)"
        let starDefaults = UserDefaults(suiteName: starSuite)!
        defer { starDefaults.removePersistentDomain(forName: starSuite) }
        let starProgress = ProgressStore(defaults: starDefaults)
        starProgress.recordWin(level: 0, stars: 3)
        starProgress.recordWin(level: 1, stars: 2)
        check(starProgress.totalStars == 5 && starProgress.stars(for: 0) == 3
              && starProgress.stars(for: 1) == 2, "Level map total stars sum per-level stars")
        starProgress.recordWin(level: 1, stars: 1)
        check(starProgress.totalStars == 5, "A worse replay never lowers the map total")
        starProgress.recordWin(level: 1, stars: 3)
        check(starProgress.totalStars == 6, "A better replay raises the map total")

        // MATCH 7 pricing table (re-derived here, not trusted from a comment).
        check(BoosterKind.undo.starterStock == 10 && BoosterKind.hint.starterStock == 5
              && BoosterKind.shuffle.starterStock == 3 && BoosterKind.extraBottle.starterStock == 3
              && BoosterKind.magicPour.starterStock == 2,
              "Starter stock: Undo 10, Hint 5, Shuffle 3, Extra Bottle 3, Magic Pour 2")
        check(BoosterKind.pack3Count == 3 && BoosterKind.pack3Price == 60
              && BoosterKind.pack10Count == 10 && BoosterKind.pack10Price == 150,
              "Coin packs: 3 for 60, 10 for 150")
        check(MetaStore.spareHolderRescueCoins == 40, "Spare-holder rescue costs 40 coins")

        // MATCH 7: Undo is stocked. The engine authorizes the spend only
        // when an undo will actually happen; at zero stock it refuses and
        // the board is untouched.
        let pkgSuite = "tidyup.tests.packagec.\(UUID().uuidString)"
        let pkgDefaults = UserDefaults(suiteName: pkgSuite)!
        defer { pkgDefaults.removePersistentDomain(forName: pkgSuite) }
        let pkgProgress = ProgressStore(defaults: pkgDefaults)
        let pkgMeta = MetaStore(defaults: pkgDefaults)
        let pkgEngine = GameEngine(levelIndex: 0, progress: pkgProgress, meta: pkgMeta)
        let pkgBefore = pkgEngine.tubes
        var undoStock = 1
        var undoCharges = 0
        func undoCharge() -> Bool {
            undoCharges += 1
            guard undoStock > 0 else { return false }
            undoStock -= 1
            return true
        }
        pkgEngine.undo(count: 1, authorize: undoCharge)
        check(undoCharges == 0, "Undo with no history never authorizes a spend")
        guard let firstMove = magicPourSolution(pkgBefore)?.first else {
            preconditionFailure("Level 0 must have a certified solution")
        }
        pkgEngine.tapTube(firstMove.from)
        pkgEngine.tapTube(firstMove.to)
        pkgEngine.setBusy(false)
        check(pkgEngine.moves == 1, "One pour made")
        pkgEngine.undo(count: 1, authorize: undoCharge)
        check(undoCharges == 1 && undoStock == 0 && pkgEngine.tubes == pkgBefore
              && pkgEngine.moves == 0, "One Undo debit restores the exact board")
        pkgEngine.tapTube(firstMove.from)
        pkgEngine.tapTube(firstMove.to)
        pkgEngine.setBusy(false)
        pkgEngine.undo(count: 1, authorize: undoCharge)
        check(undoCharges == 2 && undoStock == 0 && pkgEngine.moves == 1
              && pkgEngine.tubes != pkgBefore, "Undo at zero stock refuses and leaves the board alone")

        // MATCH 7: Hint names a real color and destination, and the
        // suggested pour is legal. No charge when there is nothing to suggest.
        var hintStock = 2
        var hintCharges = 0
        func hintCharge() -> Bool {
            hintCharges += 1
            guard hintStock > 0 else { return false }
            hintStock -= 1
            return true
        }
        pkgEngine.restart()
        // Production hint path only (r5 review N3: the dead
        // synchronous copy the tests used to assert against is
        // deleted; useHint + flushHint is what the app runs).
        check(pkgEngine.useHint(authorize: hintCharge), "Hint search starts off-main")
        check(hintCharges == 0, "No hint debit before the suggestion lands")
        pkgEngine.flushHint()
        guard let hinted = pkgEngine.hintMove else {
            preconditionFailure("Level 0 must have a hint")
        }
        check(legalPour(tubes: pkgEngine.tubes, from: hinted.from, to: hinted.to) == hinted,
              "The hinted pour is legal")
        check(pkgEngine.hintText == "Pour \(ColorCatalog.name(for: hinted.color)) onto tube \(hinted.to + 1)",
              "Hint names the color and the destination")
        check(hintCharges == 1 && hintStock == 1 && pkgEngine.hintsUsed == 1,
              "Exactly one hint debit, on landing")
        pkgEngine.clearHint()
        check(pkgEngine.hintMove == nil && pkgEngine.hintText == nil, "Dismissing the hint clears it")
        guard let solution0 = magicPourSolution(pkgEngine.tubes) else {
            preconditionFailure("Level 0 must have a certified solution")
        }
        for move in solution0 {
            pkgEngine.tapTube(move.from)
            pkgEngine.tapTube(move.to)
            pkgEngine.setBusy(false)
        }
        check(pkgEngine.won, "Level 0 wins through the hint engine")
        check(!pkgEngine.useHint(authorize: hintCharge) && hintCharges == 1,
              "A solved board has no hint and spends nothing")

        // MATCH 7: Shuffle re-mixes into a still-solvable order, certified
        // before applying; it is never a move and never charged twice.
        pkgEngine.restart()
        let shuffleBefore = pkgEngine.tubes
        guard let shuffleFirst = magicPourSolution(shuffleBefore)?.first else {
            preconditionFailure("Level 0 must have a certified solution")
        }
        pkgEngine.tapTube(shuffleFirst.from)
        pkgEngine.tapTube(shuffleFirst.to)
        pkgEngine.setBusy(false)
        var shuffleStock = 1
        var shuffleCharges = 0
        func shuffleCharge() -> Bool {
            shuffleCharges += 1
            guard shuffleStock > 0 else { return false }
            shuffleStock -= 1
            return true
        }
        check(pkgEngine.shuffle(authorize: shuffleCharge), "Shuffle certification starts after a pour")
        pkgEngine.flushShuffleCertification()
        check(shuffleCharges == 1 && shuffleStock == 0, "Exactly one shuffle debit")
        check(pkgEngine.tubes != shuffleBefore, "Shuffle changes the board")
        check(histogram(pkgEngine.tubes) == histogram(shuffleBefore), "Shuffle conserves every color")
        check(pkgEngine.moves == 1, "Shuffle is never a move")
        check(magicPourSolution(pkgEngine.tubes, nodeLimit: GameEngine.deadEndNodeLimit) != nil,
              "Shuffled board is solver-certified")
        pkgEngine.undo()
        check(pkgEngine.tubes == shuffleBefore && pkgEngine.moves == 0,
              "Undo restores the pre-shuffle board")
        check(shuffleStock == 0, "Undo never refunds a spent shuffle")
        guard let shuffleSolution = magicPourSolution(pkgEngine.tubes) else {
            preconditionFailure("Level 0 must have a certified solution")
        }
        for move in shuffleSolution {
            pkgEngine.tapTube(move.from)
            pkgEngine.tapTube(move.to)
            pkgEngine.setBusy(false)
        }
        check(pkgEngine.won && !pkgEngine.shuffle(authorize: shuffleCharge)
              && shuffleCharges == 1, "A solved board cannot be shuffled or charged")

        // MATCH 7: Extra Bottle adds a usable spare holder for the rest of
        // the level. It survives undo, vanishes on restart, and persists
        // across a relaunch.
        pkgEngine.restart()
        let bottleBefore = pkgEngine.tubes
        var bottleStock = 1
        var bottleCharges = 0
        func bottleCharge() -> Bool {
            bottleCharges += 1
            guard bottleStock > 0 else { return false }
            bottleStock -= 1
            return true
        }
        check(pkgEngine.addExtraBottle(authorize: bottleCharge), "Extra Bottle adds a tube")
        check(bottleCharges == 1 && bottleStock == 0, "Exactly one bottle debit")
        check(pkgEngine.tubes.count == bottleBefore.count + 1
              && pkgEngine.tubes.last?.isEmpty == true, "The spare tube is an empty holder")
        check(pkgEngine.extraBottleActive, "Bottle active for the rest of the level")
        check(!pkgEngine.addExtraBottle(authorize: bottleCharge) && bottleCharges == 1,
              "Only one spare holder per level, never charged twice")
        let resumedBottle = GameEngine(levelIndex: 0, progress: pkgProgress, meta: pkgMeta)
        check(resumedBottle.tubes == pkgEngine.tubes && resumedBottle.extraBottleActive,
              "Relaunch restores the spare holder")
        guard let bottleMove = magicPourSolution(pkgEngine.tubes)?.first else {
            preconditionFailure("Level 0 with a spare tube must have a solution")
        }
        pkgEngine.tapTube(bottleMove.from)
        pkgEngine.tapTube(bottleMove.to)
        pkgEngine.setBusy(false)
        pkgEngine.undo()
        check(pkgEngine.tubes.count == bottleBefore.count + 1 && pkgEngine.extraBottleActive,
              "Undo never removes the spare holder")
        pkgEngine.restart()
        check(pkgEngine.tubes == bottleBefore && !pkgEngine.extraBottleActive
              && pkgEngine.moves == 0, "Restart clears the spare holder")

        // MATCH 8: dead-end detection on a real level board, found by the
        // test's own witness hunt (BFS over legal pours, same 10k-node
        // rule as the engine). The banner state is engine.deadEnd; the
        // outs are Undo and Extra Bottle.
        var deadEngine: GameEngine?
        var deadPath: [PourMove] = []
        for index in 28..<36 {
            let board = LevelGenerator.generate(index: index).tubes
            guard let found = deadEndWitness(from: board) else { continue }
            deadEngine = GameEngine(levelIndex: index, progress: pkgProgress, meta: pkgMeta)
            deadPath = found.path
            break
        }
        guard let deadEngine else { preconditionFailure("No dead-end witness found on levels 29-36") }
        check(!deadEngine.deadEnd, "A fresh level board is never dead")
        for move in deadPath {
            deadEngine.tapTube(move.from)
            deadEngine.tapTube(move.to)
            deadEngine.setBusy(false)
        }
        deadEngine.flushDeadEndCheck()
        check(deadEngine.deadEnd, "The witness board is dead once the off-main check resolves")
        check(deadEngine.useHint(), "Dead-board hint search starts")
        deadEngine.flushHint()
        guard let backText = deadEngine.hintText,
              backText.hasPrefix("Undo "),
              let backSteps = Int(backText.split(separator: " ")[1]) else {
            preconditionFailure("A dead board must hint backwards")
        }
        check(deadEngine.hintMove == nil && backSteps >= 1,
              "Hint points backwards on a dead board")
        check(backText == "Undo \(backSteps) move\(backSteps == 1 ? "" : "s") to get unstuck",
              "Hint names the undo distance")
        deadEngine.undo(count: backSteps)
        deadEngine.flushDeadEndCheck()
        check(!deadEngine.deadEnd, "Undoing out of a dead board clears the banner state")
        deadEngine.restart()
        for move in deadPath {
            deadEngine.tapTube(move.from)
            deadEngine.tapTube(move.to)
            deadEngine.setBusy(false)
        }
        deadEngine.flushDeadEndCheck()
        check(deadEngine.deadEnd, "Replay reaches the dead board again")
        let deadTubeCount = LevelGenerator.generate(index: deadEngine.levelIndex).tubes.count
        check(deadEngine.addExtraBottle(), "A spare holder rescues the dead board")
        deadEngine.flushDeadEndCheck()
        check(!deadEngine.deadEnd, "The spare holder clears the banner state")
        check(deadEngine.tubes.count == deadTubeCount + 1, "Rescue adds exactly one tube")

        // Package C landscape + density decision (Dec 10), geometry
        // corrected Dec 11 (other-guys reviews): the cabinet runs
        // edge to edge — GameView.playRect spans the window width
        // minus panel and gap, x=0, panel flush at the trailing
        // edge. 16 Pro: board 626x329 (71.6% of 874, the mock's
        // 70-75%). SE: board 425x323. Every tube, including the +1
        // spare holder, stays inside the rect on at most two
        // shelves, at 45pt+ width, touch targets 44pt+ apart. Dense
        // bottles must beat the old 45pt floor on the 16 Pro (the
        // decoupled width model), not merely meet it.
        for (screen, leading, trailing, bottomInset) in [
            (CGSize(width: 874, height: 402), CGFloat(62), CGFloat(62), CGFloat(21)),
            (CGSize(width: 667, height: 375), CGFloat(0), CGFloat(0), CGFloat(0)),
        ] {
            // Production formula, not a hand mirror (r3 D8).
            let safeSize = CGSize(width: screen.width - leading - trailing,
                                  height: screen.height - bottomInset)
          for topReserve in [CGFloat(0), CGFloat(52)] {
            let playRect = BoardGeometry.playRect(
                safeSize: safeSize, leadingInset: leading,
                trailingInset: trailing, bottomInset: bottomInset,
                topReserve: topReserve)
            for index in 0..<LevelGenerator.totalLevels {
                let count = LevelGenerator.generate(index: index).tubes.count
                for tubes in [count, count + 1] {
                    let layout = BoardLayout(size: screen, count: tubes, playRect: playRect)
                    let rows = Set(layout.positions.map { ($0.y * 10).rounded() }).count
                    check(rows <= 2, "Density cap: at most two shelves")
                    for position in layout.positions {
                        check(position.x - layout.width / 2 >= playRect.minX - 0.1,
                              "Landscape tube fits left")
                        check(position.x + layout.width / 2 <= playRect.maxX + 0.1,
                              "Landscape tube fits right, clear of the panel")
                        check(position.y >= playRect.minY - 0.1,
                              "Landscape tube clears the bottom")
                        check(position.y + layout.segmentHeight * 4 + 30 <= playRect.maxY + 0.1,
                              "Landscape tube clears the HUD")
                    }
                    for pair in zip(layout.positions, layout.positions.dropFirst())
                    where pair.0.y == pair.1.y {
                        check(pair.1.x - pair.0.x >= 47.9,
                              "Landscape touch targets do not overlap")
                    }
                    check(layout.width >= 45, "Landscape tubes at the 45pt floor, not slivers")
                    if leading > 0 && tubes >= 13 {
                        check(layout.width > 45,
                              "Dense 16 Pro bottles beat the old 45pt floor (got \(layout.width))")
                    }
                    // Ornament clearance (r4 reviews): sign, plaque
                    // and garland leaves never intersect a bottle
                    // silhouette, dense boards included.
                    let ornaments = CabinetOrnaments.layout(
                        playRect: playRect, board: layout)
                    let silhouettes = CabinetOrnaments.silhouetteRects(layout: layout)
                    // Clearance incl. cork rack + herb bundles
                    // (r5 review N4); garland proxy covers the drawn
                    // leaf pair (centres ±3.6, 11x16 leaves) + margin.
                    var ornamentRects = [ornaments.signRect, ornaments.plaqueRect,
                                         ornaments.corkRackRect]
                    ornamentRects += ornaments.herbRects
                    for center in ornaments.garlandLeafCenters {
                        ornamentRects.append(CGRect(
                            x: center.x - 10, y: center.y - 9,
                            width: 20, height: 18))
                    }
                    for ornament in ornamentRects {
                        for silhouette in silhouettes {
                            check(!ornament.intersects(silhouette),
                                  "Ornament clears bottles at level \(index + 1)")
                        }
                    }
                    // Pip row (r6 D1): clear of the safe strip and
                    // drawn in front of bottle bases (z > 0), so
                    // no pip is half-buried at any density.
                    let pipCenters = CabinetOrnaments.pipCenters(
                        playRect: playRect, safeInset: leading,
                        count: CabinetRestoration.pieces.count)
                    // Accumulated-z wiring (r7 D1): pip must beat
                    // every bottle art layer, not just zero.
                    check(CabinetOrnaments.pipZPosition
                            > SceneZ.bottleBaseBand
                          && CabinetOrnaments.pipZPosition
                            > SceneZ.bottleGlass
                          && CabinetOrnaments.pipZPosition
                            > SceneZ.bottleTag,
                          "Pips draw in front of bottle art (SceneZ)")
                    for center in pipCenters {
                        check(center.x - CabinetOrnaments.pipRadius
                                >= playRect.minX + leading,
                              "Pip clear of leading safe strip")
                        check(center.x + CabinetOrnaments.pipRadius
                                <= playRect.maxX,
                              "Pip inside cabinet")
                    }
                }
            }
          }
        }

        // Density bands: no 11th hue anywhere, par climbs across the
        // new bands, and the dead-end oracle (10,000 nodes) still finds
        // the certified solution on sampled dense boards — a false
        // "Stuck!" on a fresh board would break the no-fail promise.
        // Magic Pour plan availability (2,000 nodes) is ASSERTED on
        // mid-run dense boards in the solver-honesty block below.
        var bandPars: [[Int]] = [[], [], []]
        var slowestGenerate: (index: Int, seconds: Double) = (-1, 0)
        for index in 0..<LevelGenerator.totalLevels {
            let t0 = Date()
            let def = LevelGenerator.generate(index: index)
            let dt = Date().timeIntervalSince(t0)
            if dt > slowestGenerate.seconds { slowestGenerate = (index, dt) }
            check(Set(def.tubes.flatMap(\.segments)).count <= ColorCatalog.names.count,
                  "No 11th hue at level \(index + 1)")
            switch index {
            case 50..<62: bandPars[0].append(def.par)
            case 62..<74: bandPars[1].append(def.par)
            case 74..<100: bandPars[2].append(def.par)
            default: break
            }
        }
        let bandMeans = bandPars.map { Double($0.reduce(0, +)) / Double($0.count) }
        FileHandle.standardError.write(Data("DENSITY: band mean pars \(bandMeans.map { String(format: "%.1f", $0) }); slowest generate level \(slowestGenerate.index + 1) \(String(format: "%.3f", slowestGenerate.seconds))s\n".utf8))
        for i in 1..<bandMeans.count {
            check(bandMeans[i] > bandMeans[i - 1], "Par climbs across density bands")
        }
        for index in [50, 61, 73, 87, 99] {
            let tubes = LevelGenerator.generate(index: index).tubes
            let t0 = Date()
            let oracle = magicPourSolution(tubes, nodeLimit: GameEngine.deadEndNodeLimit)
            let oracleDt = Date().timeIntervalSince(t0)
            check(oracle != nil, "Dead-end oracle solves fresh level \(index + 1)")
            let plan = magicPourPlan(tubes)
            FileHandle.standardError.write(Data("DENSITY: level \(index + 1) tubes=\(tubes.count) oracle=\(oracle?.count ?? -1) moves in \(String(format: "%.3f", oracleDt))s, magic plan \(plan == nil ? "nil" : "available")\n".utf8))
        }

        // Solver honesty (other-guys review, Dec 11): budget
        // exhaustion is NOT a proven dead end, Magic Pour
        // availability is ASSERTED on mid-run dense boards (not
        // printed), and the duplicated hue rotates across the top
        // band instead of always being Lemon.
        if case .exhausted = magicPourSearch(
            LevelGenerator.generate(index: 99).tubes, nodeLimit: 1) {
            // expected
        } else {
            check(false, "Node-limit exhaustion reports .exhausted, never provenDead")
        }
        for index in [73, 87, 99] {
            let tubes = LevelGenerator.generate(index: index).tubes
            guard let solution = magicPourSolution(
                tubes, nodeLimit: GameEngine.deadEndNodeLimit) else {
                check(false, "Oracle solves level \(index + 1) for mid-run replay")
                continue
            }
            for steps in [5, 10, 15] where steps < solution.count {
                var mid = tubes
                for move in solution.prefix(steps) {
                    applyPour(tubes: &mid, move: move)
                }
                check(magicPourPlan(mid) != nil,
                      "Magic Pour plan available mid-run level \(index + 1) after \(steps) pours")
                var spared = mid
                spared.append(TubeState(segments: []))
                check(magicPourPlan(spared) != nil,
                      "Magic Pour plan available mid-run +spare level \(index + 1) after \(steps) pours")
            }
        }
        var duplicateHues = Set<Int>()
        for index in 74..<100 {
            let counts = Dictionary(grouping: LevelGenerator.generate(index: index)
                .tubes.flatMap(\.segments), by: { $0 })
            for (color, segments) in counts where segments.count == 8 {
                duplicateHues.insert(color)
            }
        }
        check(duplicateHues.count > 3,
              "Duplicated hue rotates across levels 75-100 (saw \(duplicateHues.count) hues)")

        // Panel composition (r7 review): 18-20% of an 874pt
        // window, cabinet the rest.
        let panelShare = BoardGeometry.sidePanelWidth / 874
        check(panelShare >= 0.18 && panelShare <= 0.20,
              "Side panel is 18-20% of frame (got \(panelShare))")

        // Win payoff transition (r6 D2): rebuild before overlay
        // in both motion modes, unconditional on needsLayout.
        for reduce in [false, true] {
            let steps = WinPayoff.steps(reduceMotion: reduce)
            check(steps.firstIndex(of: .rebuildPayoff)!
                    < steps.firstIndex(of: .overlay)!,
                  "Payoff rebuilds before overlay (reduce=\(reduce))")
        }
        for needsLayout in [false, true] {
            for changed in [false, true] {
                check(WinPayoff.shouldRebuildPayoff(
                        needsLayout: needsLayout, countChanged: changed),
                      "Payoff rebuild unconditional")
            }
        }

        // Legacy save migration (r7 P1-2): a pre-hue-spread
        // in-progress save at a 3-color and a 7-color level
        // restores as today's isomorphic board, not a wipe.
        for index in [0, 40] {
            let migDefaults = UserDefaults(
                suiteName: "tidyup.tests.mig\(index).\(UUID().uuidString)")!
            let migProgress = ProgressStore(defaults: migDefaults)
            let fresh = LevelGenerator.generate(index: index).tubes
            let legacy = fresh.map { tube in
                TubeState(segments: tube.segments.map {
                    LevelGenerator.hueSpread.firstIndex(of: $0)!
                })
            }
            migProgress.saveRun(level: index, run: SavedRun(
                current: TurnSnapshot(tubes: legacy, moves: 0),
                history: []))
            let restored = GameEngine(levelIndex: index,
                                      progress: migProgress)
            check(restored.tubes == fresh,
                  "Legacy save migrates at level \(index + 1)")
            check(migProgress.recoveryNotice == nil,
                  "Migration shows no recovery alert level \(index + 1)")
        }

        // Hue-spread introduction (r6 review: level 1 was three
        // adjacent warm hues, zero cool). First bands must span
        // warm + cool ids: Sky (5) from level 1, Lime (3) too,
        // Grape (7) by the 4-color band.
        check(Set(LevelGenerator.colorTubes(colors: 3, duplicates: 0)) == [0, 5, 3],
              "Level 1 hues spread warm/cool (Cherry/Sky/Lime)")
        check(Set(LevelGenerator.colorTubes(colors: 4, duplicates: 0)) == [0, 5, 3, 7],
              "4-color band adds Grape")
        for colors in 3...10 {
            let ids = LevelGenerator.colorTubes(colors: colors, duplicates: 1,
                                                levelIndex: 74)
            check(Set(ids).count == colors && ids.count == colors + 1,
                  "Duplicate tube duplicates a dealt hue at \(colors) colors")
        }

        // Duplicate first contact is level 75, not 74 (r2 review
        // D0): index 73 deals zero duplicates, index 74 deals one,
        // and the dealt boards match the config.
        check(LevelGenerator.config(for: 73).duplicates == 0,
              "Level 74 config deals no duplicate")
        check(LevelGenerator.config(for: 74).duplicates == 1,
              "Level 75 config deals the first duplicate")
        let level74Counts = Dictionary(grouping: LevelGenerator.generate(index: 73)
            .tubes.flatMap(\.segments), by: { $0 })
        check(level74Counts.values.allSatisfy { $0.count == 4 },
              "Level 74 board has no duplicated color")
        let level75 = LevelGenerator.generate(index: 74)
        let level75Counts = Dictionary(grouping: level75.tubes.flatMap(\.segments),
                                       by: { $0 })
        check(level75.tubes.count == 13
              && level75Counts.values.contains { $0.count == 8 },
              "Level 75 board: 13 bottles, one color with 8 segments")
        // Solver honesty D8: a solved board is solved, never dead.
        let solvedBoard = [TubeState(segments: [0, 0, 0, 0]),
                           TubeState(segments: [])]
        if case .solved = magicPourSearch(solvedBoard) {
            // expected
        } else {
            check(false, "Solved board reports .solved, never provenDead")
        }
        // Dead-end search timing (printed for the evidence notes;
        // the search itself runs off the main thread in the app).
        let denseMid = LevelGenerator.generate(index: 99).tubes
        let searchStart = Date()
        _ = magicPourSearch(denseMid, nodeLimit: GameEngine.deadEndNodeLimit)
        FileHandle.standardError.write(Data(
            "DEADEND: 10k-node search on fresh level 100 took \(String(format: "%.3f", Date().timeIntervalSince(searchStart)))s\n".utf8))

        // MATCH 7: one atomic ledger for all five kinds.
        let boosterSuite = "tidyup.tests.boosters.\(UUID().uuidString)"
        let boosterDefaults = UserDefaults(suiteName: boosterSuite)!
        defer { boosterDefaults.removePersistentDomain(forName: boosterSuite) }
        let boosterFile = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".ai/tmp/magic-pour/\(boosterSuite).json")
        defer { try? FileManager.default.removeItem(at: boosterFile) }
        let boosterStore = StoreManager(defaults: boosterDefaults, listenForTransactions: false, inventoryFile: boosterFile)
        check(boosterStore.count(for: .undo) == 0 && boosterStore.count(for: .hint) == 0
              && boosterStore.count(for: .shuffle) == 0 && boosterStore.count(for: .extraBottle) == 0
              && boosterStore.magicPourCount == 0,
              "A fresh store starts empty (starter stock is granted by the app, not the store)")
        check(boosterStore.grantBooster(.undo, count: 3) && boosterStore.undoCount == 3,
              "Granting 3 Undos stocks 3")
        check(boosterStore.consumeBooster(.undo) && boosterStore.undoCount == 2,
              "Consuming one Undo debits one")
        check(!boosterStore.consumeBooster(.hint), "Cannot consume a Hint that was never granted")
        let relaunchedBooster = StoreManager(defaults: boosterDefaults, listenForTransactions: false, inventoryFile: boosterFile)
        check(relaunchedBooster.undoCount == 2, "Booster stock persists across relaunch")
        check(relaunchedBooster.grantBooster(.shuffle, count: 10) && relaunchedBooster.shuffleCount == 10,
              "Granting a 10-pack stocks 10")
        // Coin packs: spend 60 earned coins for 3 of a kind, 150 for 10.
        let packMeta = MetaStore(defaults: boosterDefaults)
        packMeta.earnCoins(100, source: .win)
        check(packMeta.spendCoins(BoosterKind.pack3Price, sink: .boosterPack)
              && relaunchedBooster.grantBooster(.hint, count: BoosterKind.pack3Count),
              "3-pack for 60 coins")
        check(packMeta.coins == 40 && relaunchedBooster.hintCount == 3,
              "3-pack debits 60 coins and stocks 3 Hints")
        check(!packMeta.spendCoins(BoosterKind.pack10Price, sink: .boosterPack)
              && packMeta.coins == 40 && relaunchedBooster.hintCount == 3,
              "A 10-pack for 150 coins is refused at 40 coins")
        // Starter stock: granted once, idempotent, generous on Undo.
        relaunchedBooster.grantStarterStockIfNeeded()
        check(relaunchedBooster.undoCount == 10 && relaunchedBooster.hintCount == 5
              && relaunchedBooster.shuffleCount == 10 && relaunchedBooster.extraBottleCount == 3
              && relaunchedBooster.magicPourCount == 2,
              "Starter grant tops every kind up to its starter stock")
        relaunchedBooster.grantStarterStockIfNeeded()
        check(relaunchedBooster.undoCount == 10 && relaunchedBooster.hintCount == 5
              && relaunchedBooster.shuffleCount == 10 && relaunchedBooster.extraBottleCount == 3
              && relaunchedBooster.magicPourCount == 2, "Starter grant is idempotent")
        try Data("invalid".utf8).write(to: boosterFile, options: .atomic)
        let corruptBooster = StoreManager(defaults: boosterDefaults, listenForTransactions: false, inventoryFile: boosterFile)
        check(!corruptBooster.consumeBooster(.undo), "Corrupt ledger cannot spend a new kind either")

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
        print("PASS: Package C — stocked boosters (Undo/Hint/Shuffle/Extra Bottle/Magic Pour), solver hint + certified shuffle, dead-end banner state + outs, 10 distinct color symbols, star thresholds + map totals")
        // Cabinet restoration foundation: derived from persisted
        // stars/unlocked, earned by completing levels only.
        check(CabinetRestoration.completedLevels(stars: [:], unlocked: 1, totalLevels: 100) == 0,
              "Fresh player has completed no levels")
        check(CabinetRestoration.completedLevels(stars: [0: 3, 1: 2], unlocked: 3, totalLevels: 100) == 2,
              "Stars count completed levels")
        check(CabinetRestoration.completedLevels(stars: [:], unlocked: 50, totalLevels: 100) == 49,
              "Sequential unlock floors completed count")
        check(CabinetRestoration.completedLevels(stars: [0: 0], unlocked: 1, totalLevels: 100) == 0,
              "Zero-star entries do not count as completed")
        check(CabinetRestoration.restoredPieces(completedLevels: 0).isEmpty,
              "Nothing restored before the first win")
        check(CabinetRestoration.restoredPieces(completedLevels: 1).map(\.id) == ["brass-knobs"],
              "First completed level restores the brass knobs")
        check(CabinetRestoration.restoredPieces(completedLevels: 100).count
              == CabinetRestoration.pieces.count,
              "Completing the ladder restores every piece")
        check(CabinetRestoration.nextPiece(completedLevels: 1)?.id == "herb-bundle",
              "Next piece after knobs is the herb bundle")
        check(CabinetRestoration.nextPiece(completedLevels: 100) == nil,
              "No next piece when fully restored")
        check(CabinetRestoration.newlyRestored(before: 0, after: 1)?.id == "brass-knobs",
              "Crossing a threshold names the newly restored piece")
        check(CabinetRestoration.newlyRestored(before: 1, after: 2) == nil,
              "No new piece between thresholds")
        check(Set(CabinetRestoration.pieces.map(\.id)).count == CabinetRestoration.pieces.count,
              "Restoration piece ids are unique")
        check(CabinetRestoration.pieces.map(\.requiredLevels)
              == CabinetRestoration.pieces.map(\.requiredLevels).sorted(),
              "Restoration thresholds ascend")
        print("PASS: cabinet restoration — derived progress, thresholds, next/newly-restored")
        print("PASS: Package C landscape + density — play-rect board fit on 874x402 and 667x375 (all 100 levels, +1 spare holder, two shelves max, 45pt floor), orientation lock is plist-only")
    }
}
