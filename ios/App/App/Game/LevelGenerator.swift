import Foundation

// MARK: - Deterministic RNG

/// Tiny xorshift RNG so level N is identical on every device and every launch.
/// No level storage needed; generation is cheap enough to run on demand.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        return x
    }
}

// MARK: - Level generator

enum LevelGenerator {
    static let totalLevels = 100

    /// Difficulty ramp: more colors, fewer empty tubes as levels progress.
    /// Levels 0-4 are tutorial-gentle (3 colors, 2 spare tubes).
    ///
    /// Density decision (Dec 10, Henry delegated; Codex + Claude Code both
    /// picked keeping the 240pt side panel): height binds the landscape
    /// board, not width, so two shelves hold 7 bottles per row even on
    /// the narrowest supported phone (SE) with the panel visible. The
    /// ladder therefore caps at 13 starting bottles (7+6; 14 with the
    /// +Bottle booster — Ball Sort's exact grid). Past 10 colors there
    /// is no 11th hue (Palette/ColorCatalog wrap id % 10, which would
    /// duplicate a color AND its colorblind symbol), so the top bands
    /// add duplicate tubes: a hue with two legitimate homes. Levels
    /// 0-49 are byte-identical deals — stars are stored per index, so
    /// existing bands must never change.
    static func config(for index: Int) -> (colors: Int, duplicates: Int, emptyTubes: Int) {
        switch index {
        case 0..<5: return (3, 0, 2)
        case 5..<12: return (4, 0, 2)
        case 12..<20: return (5, 0, 2)
        case 20..<28: return (6, 0, 2)
        case 28..<36: return (6, 0, 1)
        case 36..<44: return (7, 0, 1)
        case 44..<50: return (8, 0, 1)
        case 50..<62: return (9, 0, 2)
        case 62..<74: return (10, 0, 2)
        case 74..<88: return (10, 1, 2)
        default: return (10, 2, 1)
        }
    }

    /// The color ids dealt as full tubes: every color once, plus one
    /// extra tube for each duplicated color (spread across the palette
    /// so twins are not neighbouring hues).
    static func colorTubes(colors: Int, duplicates: Int) -> [Int] {
        precondition(colors <= ColorCatalog.names.count,
                     "No 11th hue: Palette/ColorCatalog wrap id % 10")
        var ids = Array(0..<colors)
        for d in 0..<duplicates {
            ids.append((d * 5 + 2) % colors)
        }
        return ids
    }

    static func generate(index: Int) -> LevelDef {
        // Dense bands (index >= 50): legal reverse moves exhaust well
        // before targetMoves, and the 1-empty final band exhausts
        // soonest — first-deal pars measured 27.0/29.6/31.7/29.8 mean
        // across bands, i.e. the top band played shallower than the one
        // below it. Bounded best-of-salts retry with a per-band par
        // floor restores the climb; deterministic (seed + salt), and
        // levels 0-49 keep the original first-deal path byte-identical.
        let parFloor: Int
        switch index {
        case 50..<62: parFloor = 28
        case 62..<74: parFloor = 31
        case 74..<88: parFloor = 34
        case 88...: parFloor = 37
        default: parFloor = 0
        }
        var salt: UInt64 = 0
        var best: (tubes: [TubeState], par: Int)?
        while true {
            var rng = SeededRNG(seed: UInt64(index &+ 1) &* 0x9E3779B97F4A7C15 &+ salt &+ 0x1234_5678)
            let (colors, duplicates, emptyTubes) = config(for: index)
            if let deal = shuffled(colorIds: colorTubes(colors: colors, duplicates: duplicates),
                                   emptyTubes: emptyTubes,
                                   targetMoves: 10 + index * 2,
                                   deepScramble: parFloor > 0, rng: &rng) {
                if deal.par >= parFloor {
                    return LevelDef(index: index, tubes: deal.tubes, par: deal.par)
                }
                if best == nil || deal.par > best!.par { best = deal }
                if salt >= 60, let best {
                    return LevelDef(index: index, tubes: best.tubes, par: best.par)
                }
            }
            salt &+= 1
        }
    }

    /// The daily board (MATCH 3): same seed for everyone each day, 4 colors
    /// + 2 empty tubes, certified solvable by the same inverse-replay check
    /// as the ladder. `index` is -1 — the daily is not a ladder level and
    /// never touches ladder progress.
    static func generateDaily(seed: UInt64) -> LevelDef {
        var salt: UInt64 = 0
        while true {
            var rng = SeededRNG(seed: seed &+ salt)
            if let deal = shuffled(colorIds: colorTubes(colors: 4, duplicates: 0),
                                   emptyTubes: 2, targetMoves: 16, rng: &rng) {
                return LevelDef(index: -1, tubes: deal.tubes, par: deal.par)
            }
            salt &+= 1
        }
    }

    /// Build a level by starting from the solved state and applying random
    /// single-segment reverse moves. Two constraints keep every inverse
    /// provably legal:
    ///  1. The segment may not land on its own color (no merging), so each
    ///     inverse is a single-segment pour and replay restores state exactly.
    ///  2. Removing the top segment must leave the same color or an empty
    ///     tube, so the inverse forward pour always has a legal destination.
    /// Every shipped level is then CERTIFIED: the recorded inverse sequence is
    /// replayed through the real gameplay rules, and the deal is accepted only
    /// if every inverse is legal and the board ends solved.
    private static func shuffled(colorIds: [Int], emptyTubes: Int, targetMoves: Int,
                                 deepScramble: Bool = false,
                                 rng: inout SeededRNG) -> (tubes: [TubeState], par: Int)? {
        let total = colorIds.count + emptyTubes
        var tubes: [TubeState] = colorIds.map { color in
            TubeState(segments: Array(repeating: color, count: tubeCapacity))
        } + Array(repeating: TubeState(segments: []), count: emptyTubes)

        struct ReverseMove { let from: Int; let to: Int; let color: Int }
        var reverse: [ReverseMove] = []

        // An attempt target, not a guaranteed shuffle length: legal reverse
        // moves can exhaust earlier. Difficulty primarily changes color/spare
        // counts; preserve the shipped deterministic deals and generous par.
        //
        // Dense bands (deepScramble) choose each reverse move greedily —
        // the move leaving the most legal reverse moves next, rng breaking
        // ties — because random choice exhausts the move set early when
        // empties are scarce (the 1-empty top band dealt shallower than
        // the band below it). Same constraints, same certification;
        // levels 0-49 and the daily keep the original random path.
        func legalReverseMoves(_ state: [TubeState], last: ReverseMove?) -> [ReverseMove] {
            var moves: [ReverseMove] = []
            for s in state.indices where !state[s].isEmpty {
                let color = state[s].segments.last!
                let below = state[s].segments.dropLast().last
                guard below == nil || below == color else { continue }
                for d in state.indices where d != s && !state[d].isFull {
                    if let last, last.from == d && last.to == s { continue }
                    if state[d].topColor == color { continue }
                    moves.append(ReverseMove(from: s, to: d, color: color))
                }
            }
            return moves
        }
        var attempts = 0
        while reverse.count < targetMoves && attempts < targetMoves * 100 {
            attempts += 1
            if deepScramble {
                let moves = legalReverseMoves(tubes, last: reverse.last)
                guard !moves.isEmpty else { break }
                var bestScore = -1
                var best: [ReverseMove] = []
                for move in moves {
                    var next = tubes
                    next[move.from].segments.removeLast()
                    next[move.to].segments.append(move.color)
                    let score = legalReverseMoves(next, last: move).count
                    if score > bestScore { bestScore = score; best = [move] }
                    else if score == bestScore { best.append(move) }
                }
                let move = best[Int.random(in: 0..<best.count, using: &rng)]
                tubes[move.from].segments.removeLast()
                tubes[move.to].segments.append(move.color)
                reverse.append(move)
                continue
            }
            let s = Int.random(in: 0..<total, using: &rng)
            let d = Int.random(in: 0..<total, using: &rng)
            if s == d { continue }
            // Never immediately undo the previous reverse move.
            if let last = reverse.last, last.from == d && last.to == s { continue }
            guard !tubes[s].isEmpty, !tubes[d].isFull else { continue }
            let color = tubes[s].segments.last!
            if tubes[d].topColor == color { continue }          // (1) no merging
            let below = tubes[s].segments.dropLast().last
            guard below == nil || below == color else { continue } // (2) clean removal
            tubes[s].segments.removeLast()
            tubes[d].segments.append(color)
            reverse.append(ReverseMove(from: s, to: d, color: color))
        }
        guard !reverse.isEmpty else { return nil }
        // No freebies: the deal must not hand the player a finished tube.
        if tubes.contains(where: { $0.isComplete }) { return nil }
        if isSolved(tubes) { return nil }
        // Genuinely mixed: at least two tubes hold more than one color.
        guard tubes.filter({ Set($0.segments).count > 1 }).count >= 2 else { return nil }

        // CERTIFY solvability through the real rules.
        var sim = tubes
        for rev in reverse.reversed() {
            guard let move = legalPour(tubes: sim, from: rev.to, to: rev.from),
                  move.color == rev.color, move.count == 1 else { return nil }
            applyPour(tubes: &sim, move: move)
        }
        guard isSolved(sim) else { return nil }

        // The inverse sequence IS a solution, so par stays fair and achievable.
        let par = reverse.count + colorIds.count
        return (tubes, par)
    }
}
