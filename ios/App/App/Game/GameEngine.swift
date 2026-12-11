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
    /// Tube count changed (Extra Bottle added): the scene rebuilds its nodes.
    case tubesChanged
    /// A hint was set or cleared: the scene re-renders its hint glow.
    case hintChanged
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
    /// MATCH 8 — dead-end detection. True the moment no solution exists
    /// from the current board (see refreshDeadEnd for the exact rule).
    /// The view shows a real banner with real outs when this is true.
    @Published private(set) var deadEnd: Bool = false
    /// MATCH 7 — the active hint, if any: the suggested pour (for the
    /// scene's glow) and the line shown to the player.
    @Published private(set) var hintMove: PourMove?
    @Published private(set) var hintText: String?
    /// Hints used this run (shown in the daily share text).
    @Published private(set) var hintsUsed: Int = 0
    /// MATCH 7 — a spare holder tube was added this run. It stays for the
    /// rest of the level (undo never removes it) and vanishes on restart.
    @Published private(set) var extraBottleActive: Bool = false
    /// Shuffle certification is running off the main thread (r3
    /// review R1: up to 100 x 10,000-node searches used to freeze
    /// the UI on tap). The panel shows a spinner and disables its
    /// cells while this is true; stock is debited only when a
    /// certified plan actually applies.
    @Published private(set) var shuffleCertifying: Bool = false
    /// A Magic Pour plan exists for the current board, as resolved
    /// by the off-main dead-end check. `canMagicPour` reads this
    /// instead of searching synchronously in a SwiftUI body.
    @Published private(set) var magicPlanAvailable: Bool = false
    /// A hint search is running off-main (r4 review D-H1: the
    /// synchronous hint could run 22,000 nodes on the main thread
    /// in the window right after a pour). Stock debits only when
    /// a suggestion lands on the unchanged board.
    @Published private(set) var hintResolving: Bool = false
    /// A Magic Pour tap latched while the off-main plan search for
    /// the current board is still running (r5 review N1: the tap
    /// used to click, haptic, and silently do nothing). The cell
    /// shows a spinner; the pour applies — and stock debits —
    /// only when the search lands with a plan for this board.
    @Published private(set) var magicTapPending: Bool = false

    /// One serial queue for all solver work (dead-end, shuffle
    /// certification): searches never pile up concurrently on the
    /// global queue burning CPU for stale boards (r3 review D5).
    private let solverQueue = DispatchQueue(label: "tidyup.solver",
                                            qos: .userInitiated)

    /// Solver budget for the dead-end rule. The Magic Pour cache
    /// (2,000 nodes) is consulted first; only when it finds no plan
    /// does this larger search run — and it runs OFF the main thread
    /// (r2 review D7), so a pour never waits on it.
    static let deadEndNodeLimit = 10_000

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

    /// Cache-only plan for tap paths: a tap must never search
    /// synchronously (r4 review D-S1 — magicPour() was one
    /// unguarded caller away from a main-thread search). The
    /// off-main dead-end check warms the cache after every pour.
    private func cachedMagicPour() -> MagicPourPlan? {
        guard let cache = magicCache, cache.board == tubes else { return nil }
        return cache.result
    }

    var canMagicPour: Bool { !busy && !won && magicPlanAvailable }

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
                turn.moves >= 0
                    // A run with a spare holder holds one tube more than
                    // the level definition; anything else is corrupt.
                    && (turn.tubes.count == def.tubes.count
                        || turn.tubes.count == def.tubes.count + 1)
                    && turn.tubes.allSatisfy { $0.segments.count <= tubeCapacity }
                    && turn.tubes.flatMap(\.segments).sorted() == colors
                    && !isSolved(turn.tubes)
            }
            func accepts(_ run: SavedRun) -> Bool {
                valid(run.current) && run.history.allSatisfy(valid)
                    && run.history.count == run.current.moves
                    && run.history.enumerated().allSatisfy {
                        $0.element.moves == $0.offset
                    }
                    && run.extraBottle == (run.current.tubes.count
                                           == def.tubes.count + 1)
            }
            // Pre-hue-spread saves (levels 1-44) hold legacy ids;
            // migrate before declaring the run invalid (r7 P1-2).
            // A save already valid today is never remapped.
            let restored = accepts(saved) ? saved
                : LevelGenerator.migrateLegacyRun(saved)
                    .flatMap { accepts($0) ? $0 : nil }
            if let restored {
                tubes = restored.current.tubes
                moves = restored.current.moves
                history = restored.history
                extraBottleActive = restored.extraBottle
                completedNotified = Set(tubes.indices.filter { tubes[$0].isComplete })
                if restored.current.tubes != saved.current.tubes {
                    progress.saveRun(level: levelIndex, run: restored)
                }
            } else {
                progress.preserveInvalidRun(level: levelIndex)
            }
        }
        refreshDeadEnd()
    }

    private func saveRun() {
        if won { progress.clearRun(level: levelIndex) }
        else { progress.saveRun(level: levelIndex, run: SavedRun(
            current: TurnSnapshot(tubes: tubes, moves: moves), history: history,
            extraBottle: extraBottleActive)) }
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
                clearHint()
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
                refreshDeadEnd()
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
    /// Stocked since Package C: the caller authorizes the spend (see
    /// GameView) and the debit happens only when an undo will actually
    /// happen — same authorize-after-plan pattern as Magic Pour. Undo never
    /// refunds a spent consumable, and it never removes a spare holder
    /// added this level (the bottle stays for the rest of the level).
    func undo(count n: Int, authorize: () -> Bool = { true }) {
        guard canUndo, authorize() else { return }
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
        // The spare holder survives undo: if the restored snapshot predates
        // it, the empty tube comes back.
        if extraBottleActive, tubes.count == initial.count {
            tubes.append(TubeState(segments: []))
        }
        clearHint()
        refreshDeadEnd()
        saveRun()
        selected = nil
        completedNotified = Set(tubes.indices.filter { tubes[$0].isComplete })
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.stateRestored)
    }

    /// Tap entry point with feedback: applies at once when the
    /// plan cache is warm; latches the tap while the off-main
    /// search for this board runs and applies (debiting only
    /// then) when it lands; reports unavailable through the
    /// completion instead of silently doing nothing (r5 N1).
    /// Completion true = poured, false = no plan / board moved on.
    func requestMagicPour(authorize: @escaping () -> Bool = { true },
                          completion: @escaping (Bool) -> Void = { _ in }) {
        guard !busy, !won, !magicTapPending else { completion(false); return }
        if let cache = magicCache, cache.board == tubes {
            guard let plan = cache.result else { completion(false); return }
            completion(applyMagicPour(plan: plan, authorize: authorize))
            return
        }
        pendingMagicPour = (tubes, authorize, completion)
        magicTapPending = true
        // No search in flight for this board (e.g. cache cleared
        // without a refresh): start one so the latch resolves.
        if pendingDeadEndBoard != tubes { refreshDeadEnd() }
    }

    private var pendingMagicPour: (board: [TubeState],
                                   authorize: () -> Bool,
                                   completion: (Bool) -> Void)?

    /// Resolve a latched Magic Pour tap once the plan for its
    /// board is known. A board change drops the latch silently
    /// (the player moved on); a landed no-plan verdict reports
    /// through the completion so the tap always answers.
    private func resolvePendingMagicPour() {
        guard let pending = pendingMagicPour else { return }
        guard pending.board == tubes else {
            pendingMagicPour = nil
            magicTapPending = false
            return
        }
        guard let cache = magicCache, cache.board == tubes else { return }
        pendingMagicPour = nil
        magicTapPending = false
        guard let plan = cache.result, !busy, !won else {
            pending.completion(false)
            return
        }
        pending.completion(applyMagicPour(plan: plan,
                                          authorize: pending.authorize))
    }

    /// Complete a tube using a certified legal prefix, never by replacing
    /// liquid. Authorization (inventory debit) happens only after a valid plan.
    /// Undo restores the board, but does not refund a spent consumable.
    @discardableResult
    func magicPour(authorize: () -> Bool = { true }) -> Bool {
        guard !busy, !won, let plan = cachedMagicPour() else { return false }
        return applyMagicPour(plan: plan, authorize: authorize)
    }

    @discardableResult
    private func applyMagicPour(plan: MagicPourPlan,
                                authorize: () -> Bool) -> Bool {
        guard authorize() else { return false }
        let result = plan.tubes
        let completed = result.indices.filter { result[$0].isComplete && !tubes[$0].isComplete }
        history.append(TurnSnapshot(tubes: tubes, moves: moves))
        tubes = result
        moves += 1
        selected = nil
        busy = true
        clearHint()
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
        refreshDeadEnd()
        saveRun()
        return true
    }

    // MARK: - Boosters (Package C, MATCH 7)

    private var hintGeneration = 0
    private var pendingHint: (generation: Int, snapshot: [TubeState],
                              historyBoards: [[TubeState]],
                              authorize: () -> Bool)?
    private var hintWork: DispatchWorkItem?

    /// Uses one Hint from stock. The search runs OFF the main
    /// thread on the serial solver queue (r4 review D-H1: up to
    /// 22,000 nodes synchronously on tap, in the window right
    /// after a pour, was the worst remaining main-thread hazard).
    /// Authorization (the stock debit) happens on the main thread
    /// only when a suggestion lands on the unchanged board — no
    /// charge for no advice, none for a stale board. Returns true
    /// when the search started.
    @discardableResult
    func useHint(authorize: @escaping () -> Bool = { true }) -> Bool {
        guard !busy, !won, !hintResolving, !isSolved(tubes) else { return false }
        hintGeneration += 1
        let generation = hintGeneration
        let snapshot = tubes
        let historyBoards = history.map(\.tubes)
        pendingHint = (generation, snapshot, historyBoards, authorize)
        hintResolving = true
        let work = DispatchWorkItem { [weak self] in
            let suggestion = Self.hintSuggestion(board: snapshot,
                                                 historyBoards: historyBoards)
            DispatchQueue.main.async {
                self?.finishHint(suggestion, generation: generation)
            }
        }
        hintWork = work
        solverQueue.async(execute: work)
        return true
    }

    private func finishHint(_ suggestion: HintSuggestion?, generation: Int) {
        guard let pending = pendingHint, pending.generation == generation else { return }
        pendingHint = nil
        hintWork = nil
        hintResolving = false
        guard tubes == pending.snapshot, !won,
              let suggestion, pending.authorize() else { return }
        hintMove = suggestion.move
        hintText = suggestion.text
        hintsUsed += 1
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.hintChanged)
    }

    /// Resolve a pending hint search synchronously. For tests:
    /// same verdict, same debit rule.
    func flushHint() {
        guard let pending = pendingHint else { return }
        hintWork?.cancel()
        hintWork = nil
        let suggestion = Self.hintSuggestion(board: pending.snapshot,
                                             historyBoards: pending.historyBoards)
        finishHint(suggestion, generation: pending.generation)
    }

    /// Pure hint computation over a snapshot (solver queue / tests).
    private static func hintSuggestion(board: [TubeState],
                                       historyBoards: [[TubeState]]) -> HintSuggestion? {
        guard !isSolved(board) else { return nil }
        if let plan = magicPourPlan(board), let first = plan.moves.first {
            let text = "Pour \(ColorCatalog.name(for: first.color)) onto tube \(first.to + 1)"
            return HintSuggestion(move: first, undoSteps: 0, text: text)
        }
        guard !historyBoards.isEmpty else { return nil }
        for steps in 1...min(historyBoards.count, 10) {
            let past = historyBoards[historyBoards.count - steps]
            if magicPourSolution(past, nodeLimit: 2_000) != nil {
                let text = "Undo \(steps) move\(steps == 1 ? "" : "s") to get unstuck"
                return HintSuggestion(move: nil, undoSteps: steps, text: text)
            }
        }
        return nil
    }

    /// Clears the active hint (a pour, undo, shuffle, restart, or dismiss).
    func clearHint() {
        guard hintMove != nil || hintText != nil else { return }
        hintMove = nil
        hintText = nil
        onEvent?(.hintChanged)
    }

    /// Outcome of an asynchronous shuffle certification.
    enum ShuffleResult {
        case applied
        /// No certified mix found: never charged.
        case noSafeShuffle
        /// The board changed while certifying: dropped, never charged.
        case stale
    }

    private var shuffleGeneration = 0
    private var pendingShuffle: (generation: Int, snapshot: [TubeState],
                                 authorize: () -> Bool,
                                 completion: ((ShuffleResult) -> Void)?)?
    private var shuffleWork: DispatchWorkItem?

    /// Re-mixes the board into a fresh order that can still be solved.
    /// Only incomplete, non-empty tubes re-mix; finished tubes stay locked,
    /// empty tubes stay empty, and every color total is conserved. The
    /// result is certified with the solver BEFORE it is applied — an
    /// uncertified shuffle is never shown and never charged. Not a move,
    /// and it pushes no undo snapshot (undo restores the last pour's
    /// snapshot, which predates the shuffle).
    ///
    /// Certification runs OFF the main thread (r3 review R1: up to
    /// 100 attempts x 10,000 nodes synchronously on tap was the
    /// worst remaining main-thread hazard). Returns true when
    /// certification started; `completion` reports the outcome on
    /// the main thread. Authorization (the stock debit) happens
    /// only when a certified plan applies to the unchanged board.
    @discardableResult
    func shuffle(authorize: @escaping () -> Bool = { true },
                 completion: ((ShuffleResult) -> Void)? = nil) -> Bool {
        guard !busy, !won, !shuffleCertifying, !isSolved(tubes) else {
            return false
        }
        shuffleGeneration += 1
        let generation = shuffleGeneration
        let snapshot = tubes
        pendingShuffle = (generation, snapshot, authorize, completion)
        shuffleCertifying = true
        let work = DispatchWorkItem { [weak self] in
            let plan = Self.shufflePlan(from: snapshot)
            DispatchQueue.main.async {
                self?.finishShuffle(plan: plan, generation: generation)
            }
        }
        shuffleWork = work
        solverQueue.async(execute: work)
        return true
    }

    /// Apply (or drop) a finished certification. Main thread only.
    private func finishShuffle(plan: [TubeState]?, generation: Int) {
        guard let pending = pendingShuffle,
              pending.generation == generation else { return }
        pendingShuffle = nil
        shuffleWork = nil
        shuffleCertifying = false
        guard tubes == pending.snapshot, !won else {
            pending.completion?(.stale)
            return
        }
        guard let plan, pending.authorize() else {
            pending.completion?(.noSafeShuffle)
            return
        }
        tubes = plan
        selected = nil
        clearHint()
        refreshDeadEnd()
        saveRun()
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.stateRestored)
        pending.completion?(.applied)
    }

    /// Resolve any pending shuffle certification synchronously.
    /// For tests: cancels the background work and certifies on the
    /// spot, same verdict, same debit rule.
    func flushShuffleCertification() {
        guard let pending = pendingShuffle else { return }
        shuffleWork?.cancel()
        shuffleWork = nil
        let plan = Self.shufflePlan(from: pending.snapshot)
        finishShuffle(plan: plan, generation: pending.generation)
    }

    /// Invalidate a pending certification because the board is
    /// about to change another way. The background result, when it
    /// lands, finds no pending entry and is dropped uncharged.
    private func cancelPendingShuffle() {
        guard pendingShuffle != nil else { return }
        shuffleGeneration += 1
        shuffleWork?.cancel()
        shuffleWork = nil
        let completion = pendingShuffle?.completion
        pendingShuffle = nil
        shuffleCertifying = false
        completion?(.stale)
    }

    private static func shufflePlan(from tubes: [TubeState]) -> [TubeState]? {
        let pool = tubes.indices.filter { !tubes[$0].isEmpty && !tubes[$0].isComplete }
        guard pool.count >= 2 else { return nil }
        let counts = pool.map { tubes[$0].segments.count }
        let segments = pool.flatMap { tubes[$0].segments }
        var rng = SystemRandomNumberGenerator()
        // 100 attempts, not 24: a random mix is only accepted when the
        // solver finds a solution within the node budget, and for some
        // boards (fresh level 29) the hit rate is low enough that 24
        // tries can all miss — run 48323781338 showed the "No safe
        // shuffle" alert on a legal shuffle tap. More tries cost only
        // the rare all-miss path; a hit usually lands in the first few.
        for _ in 0..<100 {
            var mixed = segments
            mixed.shuffle(using: &rng)
            var next = tubes
            var offset = 0
            for (k, idx) in pool.enumerated() {
                next[idx].segments = Array(mixed[offset..<(offset + counts[k])])
                offset += counts[k]
            }
            guard next != tubes, !isSolved(next) else { continue }
            guard magicPourSolution(next, nodeLimit: deadEndNodeLimit) != nil else { continue }
            return next
        }
        return nil
    }

    /// Adds a spare holder tube for the rest of the level. Once per level;
    /// undo never removes it and restart clears it. Pushes no undo
    /// snapshot (see shuffle), so the saved-run invariant
    /// (history.count == moves) still holds.
    @discardableResult
    func addExtraBottle(authorize: () -> Bool = { true }) -> Bool {
        guard !busy, !won, !extraBottleActive, authorize() else { return false }
        tubes.append(TubeState(segments: []))
        extraBottleActive = true
        selected = nil
        clearHint()
        refreshDeadEnd()
        saveRun()
        SoundManager.shared.play(.click)
        Haptics.tap()
        onEvent?(.tubesChanged)
        return true
    }

    // MARK: - Dead-end detection (MATCH 8)

    /// Pending dead-end search: generation + board snapshot, so a
    /// result computed for a stale board is dropped, never applied.
    private var deadEndGeneration = 0
    private var pendingDeadEndBoard: [TubeState]?
    private var deadEndWork: DispatchWorkItem?

    /// The dead-end rule: the board is dead when no solution exists
    /// from it. The Magic Pour plan search (2,000 nodes) runs first
    /// — a plan means the board is alive and no big search runs.
    /// Only when no short plan exists does the 10,000-node search
    /// run. BOTH stages run OFF the main thread on the serial
    /// solver queue (r3 review R2/D5: the 2,000-node gate used to
    /// run synchronously per pour, and the 10k stage piled up on
    /// the concurrent global queue). Only a PROVEN dead board
    /// lights "Stuck!": budget exhaustion is not proof (false-
    /// Stuck! risk). The banner may land a beat after the pour;
    /// the board itself never waits. A resolved plan also warms
    /// the Magic Pour cache, so canMagicPour/hint never re-search.
    private func refreshDeadEnd() {
        // Any board change invalidates a pending shuffle
        // certification for the previous board.
        cancelPendingShuffle()
        // A latched Magic Pour for a board the player has moved
        // on from drops silently (no debit, no stale apply).
        if let pending = pendingMagicPour, pending.board != tubes {
            pendingMagicPour = nil
            magicTapPending = false
        }
        deadEndGeneration += 1
        deadEndWork?.cancel()
        deadEndWork = nil
        pendingDeadEndBoard = nil
        // Retain the previous availability while the search
        // resolves (r4 review D-U1: clearing it here greyed Magic
        // Pour out after every pour). A tap in the window is safe:
        // magicPour() reads the cache for THIS board only, so a
        // stale true can never spend or apply a stale plan.
        guard !won, !isSolved(tubes) else {
            deadEnd = false
            magicPlanAvailable = false
            if let pending = pendingMagicPour {
                pendingMagicPour = nil
                magicTapPending = false
                pending.completion(false)
            }
            return
        }
        // Cache hit: no search at all, verdict is immediate.
        if let cache = magicCache, cache.board == tubes {
            magicPlanAvailable = cache.result != nil
            resolvePendingMagicPour()
            if cache.result != nil { deadEnd = false; return }
        }
        let snapshot = tubes
        let generation = deadEndGeneration
        pendingDeadEndBoard = snapshot
        let work = DispatchWorkItem { [weak self] in
            let plan = magicPourPlan(snapshot)
            let proven: Bool
            if plan != nil {
                proven = false
            } else if case .provenDead = magicPourSearch(
                snapshot, nodeLimit: Self.deadEndNodeLimit, depthLimit: 128) {
                proven = true
            } else {
                proven = false
            }
            DispatchQueue.main.async {
                guard let self, self.deadEndGeneration == generation,
                      self.tubes == snapshot else { return }
                self.pendingDeadEndBoard = nil
                self.deadEndWork = nil
                self.magicCache = (snapshot, plan)
                self.magicPlanAvailable = plan != nil
                self.deadEnd = proven
                self.resolvePendingMagicPour()
            }
        }
        deadEndWork = work
        solverQueue.async(execute: work)
    }

    /// Resolve any pending dead-end search synchronously. For tests
    /// (and any caller that must know NOW): cancels the background
    /// work and computes the same verdict on the spot.
    func flushDeadEndCheck() {
        guard let snapshot = pendingDeadEndBoard else { return }
        deadEndWork?.cancel()
        deadEndWork = nil
        pendingDeadEndBoard = nil
        deadEndGeneration += 1
        guard tubes == snapshot, !won, !isSolved(tubes) else {
            deadEnd = false
            magicPlanAvailable = false
            return
        }
        let plan = plannedMagicPour()
        magicPlanAvailable = plan != nil
        if plan != nil {
            deadEnd = false
        } else if case .provenDead = magicPourSearch(
            snapshot, nodeLimit: Self.deadEndNodeLimit, depthLimit: 128) {
            deadEnd = true
        } else {
            deadEnd = false
        }
        resolvePendingMagicPour()
    }

    func restart() {
        guard !busy else { return }
        pendingMagicPour = nil
        magicTapPending = false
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
        extraBottleActive = false
        hintsUsed = 0
        clearHint()
        refreshDeadEnd()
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
        starsForMoves(moves, par: par)
    }
}
