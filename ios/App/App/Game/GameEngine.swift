import Foundation
import Combine

/// Visual events the SpriteKit scene animates. The engine owns the rules and
/// state; the scene owns the juice. Sound and haptics are triggered by the
/// scene so they stay in sync with the animation.
enum GameEvent {
    case selected(Int)
    case deselected(Int)
    case pour(PourMove)
    case tubeCompleted(Int)
    case levelWon(stars: Int)
    case illegal(Int)
    case stateRestored
}

final class GameEngine: ObservableObject {
    @Published private(set) var tubes: [TubeState]
    @Published private(set) var selected: Int? = nil
    @Published private(set) var moves: Int = 0
    @Published private(set) var busy: Bool = false
    @Published private(set) var won: Bool = false
    @Published private(set) var showWinOverlay: Bool = false
    @Published private(set) var lastStars: Int = 0
    /// The reward paid for the most recent win, if any. The view shows it in
    /// the win overlay and grants a level-up booster through StoreManager.
    @Published private(set) var lastReward: WinReward?

    let levelIndex: Int
    let par: Int
    /// True for the Daily Challenge board: no ladder progress, no win-streak
    /// stake, reward paid once per day through DailyStore.
    let isDaily: Bool
    private let daily: DailyStore?

    /// Wired by the view to the SpriteKit scene.
    var onEvent: ((GameEvent) -> Void)?

    var levelNumber: Int { levelIndex + 1 }
    var canUndo: Bool { !history.isEmpty && !busy && !won }

    private var magicCache: (board: [TubeState], result: MagicPourPlan?)?

    private func plannedMagicPour() -> MagicPourPlan? {
        if let cache = magicCache, cache.board == tubes { return cache.result }
        let result = magicPourPlan(tubes)
        magicCache = (tubes, result)
        return result
    }

    var canMagicPour: Bool { !busy && !won && plannedMagicPour() != nil }

    private let initial: [TubeState]
    private var history: [TurnSnapshot] = []
    private var completedNotified: Set<Int> = []
    private let progress: ProgressStore
    private let meta: MetaStore

    convenience init(levelIndex: Int, progress: ProgressStore = .shared, meta: MetaStore = .shared) {
        let def = LevelGenerator.generate(index: levelIndex)
        self.init(def: def, levelIndex: levelIndex, progress: progress, meta: meta, daily: nil)
    }

    /// Daily Challenge engine. The board comes from the UTC-date seed; the
    /// mid-run save lives under level -1 so it can never collide with a
    /// ladder level, and a win never touches ladder stars or unlocks.
    convenience init(dailyDef: LevelDef, daily: DailyStore,
                     progress: ProgressStore = .shared, meta: MetaStore = .shared) {
        self.init(def: dailyDef, levelIndex: -1, progress: progress, meta: meta, daily: daily)
    }

    private init(def: LevelDef, levelIndex: Int, progress: ProgressStore, meta: MetaStore,
                 daily: DailyStore?) {
        self.levelIndex = levelIndex
        self.par = def.par
        self.tubes = def.tubes
        self.initial = def.tubes
        self.isDaily = daily != nil
        self.daily = daily
        self.progress = progress
        self.meta = meta
        if let saved = progress.loadRun(level: levelIndex) {
            let colors = def.tubes.flatMap(\.segments).sorted()
            func valid(_ turn: TurnSnapshot) -> Bool {
                turn.moves >= 0 && turn.tubes.count == def.tubes.count
                    && turn.tubes.allSatisfy { $0.segments.count <= tubeCapacity }
                    && turn.tubes.flatMap(\.segments).sorted() == colors
                    && !isSolved(turn.tubes)
            }
            if valid(saved.current), saved.history.allSatisfy(valid),
               saved.history.count == saved.current.moves,
               saved.history.enumerated().allSatisfy({ $0.element.moves == $0.offset }) {
                tubes = saved.current.tubes
                moves = saved.current.moves
                history = saved.history
                completedNotified = Set(tubes.indices.filter { tubes[$0].isComplete })
            } else {
                progress.preserveInvalidRun(level: levelIndex)
            }
        }
    }

    private func saveRun() {
        if won { progress.clearRun(level: levelIndex) }
        else { progress.saveRun(level: levelIndex, run: SavedRun(
            current: TurnSnapshot(tubes: tubes, moves: moves), history: history)) }
    }

    /// Called by the scene to lock/unlock input around animations.
    func setBusy(_ value: Bool) {
        busy = value
    }

    /// Called by the scene after the win celebration finishes.
    func celebrationFinished() {
        showWinOverlay = true
    }

    // MARK: - Input

    func tapTube(_ i: Int) {
        guard !busy, !won, tubes.indices.contains(i) else { return }
        if let s = selected {
            if s == i {
                selected = nil
                onEvent?(.deselected(i))
            } else if let move = legalPour(tubes: tubes, from: s, to: i) {
                history.append(TurnSnapshot(tubes: tubes, moves: moves))
                applyPour(tubes: &tubes, move: move)
                moves += 1
                selected = nil
                busy = true
                onEvent?(.pour(move))
                let completedIdx = move.to
                if tubes[completedIdx].isComplete && !completedNotified.contains(completedIdx) {
                    completedNotified.insert(completedIdx)
                    onEvent?(.tubeCompleted(completedIdx))
                }
                if isSolved(tubes) {
                    won = true
                    recordWin()
                    onEvent?(.levelWon(stars: lastStars))
                }
                saveRun()
            } else {
                onEvent?(.illegal(i))
            }
        } else {
            guard !tubes[i].isEmpty, !tubes[i].isComplete else { return }
            selected = i
            onEvent?(.selected(i))
        }
    }

    func undo() {
        undo(count: 1)
    }

    /// Undoes up to `n` moves at once (Second Chance booster).
    func undo(count n: Int) {
        var remaining = max(1, n)
        var restored = false
        while remaining > 0, canUndo {
            guard let last = history.popLast() else { break }
            tubes = last.tubes
            moves = last.moves
            remaining -= 1
            restored = true
        }
        guard restored else { return }
        saveRun()
        selected = nil
        completedNotified = Set(tubes.indices.filter { tubes[$0].isComplete })
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.stateRestored)
    }

    /// Complete a tube using a certified legal prefix, never by replacing
    /// liquid. Authorization (inventory debit) happens only after a valid plan.
    /// Undo restores the board, but does not refund a spent consumable.
    @discardableResult
    func magicPour(authorize: () -> Bool = { true }) -> Bool {
        guard !busy, !won, let plan = plannedMagicPour(), authorize() else { return false }
        let result = plan.tubes
        let completed = result.indices.filter { result[$0].isComplete && !tubes[$0].isComplete }
        history.append(TurnSnapshot(tubes: tubes, moves: moves))
        tubes = result
        moves += 1
        selected = nil
        busy = true
        for move in plan.moves { onEvent?(.pour(move)) }
        for idx in completed where !completedNotified.contains(idx) {
            busy = true
            completedNotified.insert(idx)
            onEvent?(.tubeCompleted(idx))
        }
        if isSolved(tubes) {
            won = true
            recordWin()
            onEvent?(.levelWon(stars: lastStars))
        }
        saveRun()
        return true
    }

    func restart() {
        guard !busy else { return }
        // STREAK RULE (see MetaStore): restarting before winning ends the
        // current win streak. Restart stays free — no hearts, no cost.
        // Restarting after a win (Replay) does not touch the streak.
        // The daily board is never part of the ladder streak.
        if !won, !isDaily { meta.endStreak() }
        tubes = initial
        moves = 0
        selected = nil
        won = false
        showWinOverlay = false
        history = []
        completedNotified = []
        progress.clearRun(level: levelIndex)
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.stateRestored)
    }

    // MARK: - Scoring

    /// Records a win once, in one place, for both win paths (tap pour and
    /// Magic Pour). Stars go to ProgressStore; coins/XP/streak go to MetaStore.
    /// A daily win pays once per day through DailyStore/MetaStore and never
    /// touches ladder stars, unlocks, or the win streak.
    private func recordWin() {
        lastStars = earnedStars()
        if isDaily {
            if let daily, daily.recordCompletion(stars: lastStars, moves: moves) {
                lastReward = meta.recordDailyWin()
            } else {
                lastReward = nil
            }
            return
        }
        let isFirstWin = progress.stars(for: levelIndex) == 0
        progress.recordWin(level: levelIndex, stars: lastStars)
        lastReward = meta.recordWin(levelIndex: levelIndex, isFirstWin: isFirstWin,
                                    stars: lastStars)
    }

    /// STREAK RULE (see MetaStore): leaving a level before winning ends the
    /// current win streak. Leaving after a win does nothing — the streak was
    /// already banked when the level was won.
    func endStreakForLeaving() {
        guard !won, !isDaily else { return }
        meta.endStreak()
    }

    private func earnedStars() -> Int {
        if moves <= par { return 3 }
        if moves <= Int(Double(par) * 1.6) { return 2 }
        return 1
    }
}
