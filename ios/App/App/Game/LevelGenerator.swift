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
    /// picked keeping the side panel; r6 shrank it 240->168pt): height binds the landscape
    /// board, not width, so two shelves hold 7 bottles per row even on
    /// the narrowest supported phone (SE) with the panel visible. The
    /// ladder therefore caps at 13 starting bottles (7+6; 14 with the
    /// +Bottle booster — Ball Sort's exact grid). Past 10 colors there
    /// is no 11th hue (Palette/ColorCatalog wrap id % 10, which would
    /// duplicate a color AND its colorblind symbol), so the top bands
    /// add duplicate tubes: a hue with two legitimate homes. Deals
    /// are isomorphic under the hue-spread permutation (same shapes
    /// and pars), so stored stars per index stay valid; in-progress
    /// saves migrate through `migrateLegacyRun` below.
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
        // Top band measured, not assumed: (10, 2, 1) dealt shallower
        // than (10, 1, 2) — one empty starves the reverse shuffle
        // (band mean par 32.0 vs 34.9, CI 48741515095) — so the ladder
        // tops out at one duplicate with two empties, par climbing.
        default: return (10, 1, 2)
        }
    }

    /// The color ids dealt as full tubes: every color once, plus one
    /// extra tube for each duplicated color (spread across the palette
    /// so twins are not neighbouring hues).
    /// Hue-spread introduction order (see colorTubes). Also the
    /// legacy-save migration map: pre-spread saves dealt raw ids
    /// 0..<colors, so legacy id i is today's hueSpread[i].
    static let hueSpread = [0, 5, 3, 7, 1, 4, 2, 6, 8, 9]

    /// Rewrite a pre-hue-spread saved run into today's ids
    /// (r7 review P1-2: levels 1-44 in-progress saves were wiped
    /// on update because the validator compares ids by value).
    /// Returns nil if any segment id is outside the legacy range.
    static func migrateLegacyRun(_ run: SavedRun) -> SavedRun? {
        func map(_ tubes: [TubeState]) -> [TubeState]? {
            var out: [TubeState] = []
            for tube in tubes {
                var segments: [Int] = []
                for id in tube.segments {
                    guard hueSpread.indices.contains(id) else { return nil }
                    segments.append(hueSpread[id])
                }
                out.append(TubeState(segments: segments))
            }
            return out
        }
        guard let current = map(run.current.tubes) else { return nil }
        var history: [TurnSnapshot] = []
        for turn in run.history {
            guard let tubes = map(turn.tubes) else { return nil }
            history.append(TurnSnapshot(tubes: tubes, moves: turn.moves))
        }
        return SavedRun(
            current: TurnSnapshot(tubes: current, moves: run.current.moves),
            history: history, extraBottle: run.extraBottle)
    }

    static func colorTubes(colors: Int, duplicates: Int,
                           levelIndex: Int = 0) -> [Int] {
        precondition(colors <= ColorCatalog.names.count,
                     "No 11th hue: Palette/ColorCatalog wrap id % 10")
        // Hue-spread introduction order (r6 review: level 1 dealt
        // ids 0/1/2 = pink/orange/yellow, zero cool hue in the
        // acquisition frame). Prefixes spread across the wheel:
        // Cherry, Sky, Lime, Grape, Tangerine, Mint, Lemon,
        // Blueberry, Bubblegum, Lagoon. Deals stay isomorphic —
        // same shapes/pars, permuted identities — so stored
        // stars per index remain valid.
        var ids = Array(hueSpread.prefix(colors))
        // The duplicated hue rotates by level (step 3, coprime with
        // 10): the old constant formula made Lemon the duplicate in
        // every level 74-100, and collided with itself at
        // duplicates >= 3. Step 3 also keeps multiple twins distinct
        // and non-neighbouring.
        for d in 0..<duplicates {
            ids.append(ids[(2 + levelIndex * 3 + d * 3) % colors])
        }
        return ids
    }

    static func generate(index: Int) -> LevelDef {
        // Dense bands (index >= 50): legal reverse moves exhaust well
        // before targetMoves, so first-deal pars plateau (measured
        // 27.0/29.6/31.7 mean across bands). Bounded best-of-salts
        // retry with a per-band par floor restores the climb;
        // deterministic (seed + salt), and levels 0-49 keep the
        // original first-deal path byte-identical.
        let parFloor: Int
        switch index {
        case 50..<62: parFloor = 28
        case 62..<74: parFloor = 31
        case 74...: parFloor = 34
        default: parFloor = 0
        }
        var salt: UInt64 = 0
        var best: (tubes: [TubeState], par: Int)?
        while true {
            var rng = SeededRNG(seed: UInt64(index &+ 1) &* 0x9E3779B97F4A7C15 &+ salt &+ 0x1234_5678)
            let (colors, duplicates, emptyTubes) = config(for: index)
            if let deal = shuffled(colorIds: colorTubes(colors: colors, duplicates: duplicates,
                                         levelIndex: index),
                                   emptyTubes: emptyTubes,
                                   targetMoves: 10 + index * 2, rng: &rng) {
                if deal.par >= parFloor {
                    return LevelDef(index: index, tubes: deal.tubes, par: deal.par)
                }
                if best == nil || deal.par > best!.par { best = deal }
            }
            // Bailout OUTSIDE the `if let`: if every salt past 60
            // deals nil, the old code spun forever even with a best
            // deal in hand (unbounded main-thread loop at level load).
            if salt >= 60, let best {
                return LevelDef(index: index, tubes: best.tubes, par: best.par)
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
        var attempts = 0
        while reverse.count < targetMoves && attempts < targetMoves * 100 {
            attempts += 1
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
