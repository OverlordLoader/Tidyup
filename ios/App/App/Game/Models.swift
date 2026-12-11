import Foundation

/// Number of liquid segments a tube holds.
let tubeCapacity = 4

// MARK: - Color catalog (single source of truth)

///
/// Names and colorblind symbols for the 10 liquid colors. Palette.swift
/// derives its GameColor list from these names, and the engine (hint text)
/// and the unit tests share them — one table, no drift.
///
/// MATCH 20: every color carries its own distinct symbol, rendered ON the
/// liquid (see BottleNode / LiquidRenderer, symbols mode only — standard
/// mode shows clean liquid). VoiceOver keeps the color names.
enum ColorSymbol: String, CaseIterable {
    case circle, triangle, square, diamond, star, heart, hexagon, crescent, plus, bolt
}

enum ColorCatalog {
    static let names = ["Cherry", "Tangerine", "Lemon", "Lime", "Mint",
                        "Sky", "Blueberry", "Grape", "Bubblegum", "Lagoon"]
    /// Same order as `names`: color id -> its distinct symbol.
    static let symbols: [ColorSymbol] = [.circle, .triangle, .square, .diamond, .star,
                                          .heart, .hexagon, .crescent, .plus, .bolt]

    static func name(for id: Int) -> String { names[id % names.count] }
    static func symbol(for id: Int) -> ColorSymbol { symbols[id % symbols.count] }
}

// MARK: - Model

/// One tube. `segments` runs bottom -> top and holds color ids.
struct TubeState: Equatable, Codable {
    var segments: [Int]

    var isEmpty: Bool { segments.isEmpty }
    var isFull: Bool { segments.count >= tubeCapacity }
    var isComplete: Bool { segments.count == tubeCapacity && Set(segments).count == 1 }
    var topColor: Int? { segments.last }

    /// Length of the contiguous run of the top color.
    var topRunLength: Int {
        guard let top = segments.last else { return 0 }
        var n = 0
        for s in segments.reversed() {
            if s == top { n += 1 } else { break }
        }
        return n
    }
}

/// A single legal pour of the top color run from one tube to another.
struct PourMove: Equatable {
    let from: Int
    let to: Int
    let color: Int
    let count: Int
}

struct LevelDef {
    let index: Int          // 0-based
    let tubes: [TubeState]
    let par: Int            // moves for 3 stars
}

struct TurnSnapshot: Codable {
    let tubes: [TubeState]
    let moves: Int
}

struct SavedRun: Codable {
    let current: TurnSnapshot
    let history: [TurnSnapshot]
    /// True when a spare holder tube was added this run (Package C): the
    /// saved board then holds one tube more than the level definition.
    /// Defaulted so older saves decode as `false`. `var` (not `let`):
    /// a `let` with a default cannot be set by any initializer, so the
    /// memberwise init would not accept it — the value is never mutated
    /// after construction.
    var extraBottle: Bool = false
}

/// Shared geometry is executable without SpriteKit so every level size can
/// be checked against narrow screens. Keep space for HUD and bottom controls.
struct BoardLayout {
    let width: CGFloat
    let segmentHeight: CGFloat
    let positions: [CGPoint]

    init(size: CGSize, count: Int) {
        self.init(size: size, count: count, playRect: nil)
    }

    /// Landscape layout: `playRect` is the board's sub-rect inside `size`,
    /// in the same y-up coordinate space (the side panel and HUD live
    /// outside it). With a play rect the board goes wide — column counts
    /// are chosen to maximize tube size, preferring a balanced one- or
    /// two-row spread over the portrait stack. Without one the portrait
    /// math is unchanged (full-width grid, 240pt vertical reserve).
    init(size: CGSize, count: Int, playRect: CGRect?) {
        let rect: CGRect
        if let playRect {
            rect = playRect
        } else {
            rect = CGRect(x: 0, y: 120, width: size.width,
                          height: max(1, size.height - 240))
        }
        let availableWidth = max(1, rect.width - (playRect == nil ? 40 : 32))
        let availableHeight = max(1, rect.height - (playRect == nil ? 0 : 16))
        let columns: Int
        if playRect == nil {
            // Portrait is legacy (the game is landscape-locked), but the
            // layout must still fit: past 12 tubes 5 columns overflow a
            // 430pt-wide portrait rect, so dense boards drop to 4.
            columns = count <= 4 ? count : (count <= 6 ? 3 : (count <= 8 ? 4 : (count <= 12 ? 5 : 4)))
        } else {
            columns = Self.wideColumns(count: count, availableWidth: availableWidth,
                                       availableHeight: availableHeight)
        }
        let rows = (count + columns - 1) / columns
        let horizontal = availableWidth / (CGFloat(columns) * 68 + CGFloat(columns - 1) * 20)
        let vertical = max(0.05, (availableHeight - CGFloat(rows) * 30)
            / (CGFloat(rows) * 184 + CGFloat(rows - 1) * 30))
        let scale = min(1, horizontal, vertical)
        // Landscape only (playRect != nil): whole-point tube widths
        // floored at 45pt. The tube button frame is max(44, width), but
        // XCTest derives the reported width from the frame edges in
        // floating point and can read a true 44.0 back as
        // 43.999999999999986 — a floor of exactly 44 would fail the same
        // way, so the floor carries a full point of margin. Applied
        // here, before gapX/positions, so the grid stays consistent.
        // Portrait (nil play rect) is byte-identical: 68 * scale.
        let width: CGFloat
        if playRect == nil {
            width = 68 * scale
        } else {
            width = max(45, ceil(68 * scale))
        }
        let segmentHeight = 46 * scale
        self.width = width
        self.segmentHeight = segmentHeight
        // A short viewport may shrink art more than touch targets. Keep tube
        // centers at least 48pt apart so 44pt accessible controls don't overlap.
        let gapX = max(20 * scale, 48 - width)
        let gapY = 30 * scale
        let height = segmentHeight * CGFloat(tubeCapacity) + 30
        let gridHeight = CGFloat(rows) * height + CGFloat(rows - 1) * gapY
        let top = rect.midY + gridHeight / 2
        positions = (0..<count).map { index in
            let row = index / columns
            let column = index % columns
            let inRow = min(columns, count - row * columns)
            let rowWidth = CGFloat(inRow) * width + CGFloat(inRow - 1) * gapX
            return CGPoint(x: rect.midX - rowWidth / 2 + CGFloat(column) * (width + gapX) + width / 2,
                           y: top - CGFloat(row) * (height + gapY) - height)
        }
    }

    /// Wide-board column search: the column count that makes tubes biggest.
    /// Ties break toward a balanced last row (no lone tube stranded on a
    /// second row), then toward more columns (a wider spread).
    ///
    /// The 45pt landscape width floor participates in the search: a
    /// candidate whose RENDERED row (floored width + real gap) exceeds
    /// the available width is rejected, however good its modelled scale.
    /// Without this, a 15-bottle board on an SE chose 8 columns and laid
    /// out 440.9pt of bottles inside a 427pt play rect — tubes drawn
    /// into the side panel (density decision, Dec 10).
    private static func wideColumns(count: Int, availableWidth: CGFloat,
                                    availableHeight: CGFloat) -> Int {
        guard count > 4 else { return count }
        var bestColumns = count
        var bestScale: CGFloat = -1
        var bestShortfall = Int.max
        for columns in 1...count {
            let rows = (count + columns - 1) / columns
            let horizontal = availableWidth / (CGFloat(columns) * 68 + CGFloat(columns - 1) * 20)
            let vertical = max(0.05, (availableHeight - CGFloat(rows) * 30)
                / (CGFloat(rows) * 184 + CGFloat(rows - 1) * 30))
            let scale = min(1, horizontal, vertical)
            let renderedWidth = max(45, ceil(68 * scale))
            let renderedGap = max(20 * scale, 48 - renderedWidth)
            let rowWidth = CGFloat(columns) * renderedWidth
                + CGFloat(columns - 1) * renderedGap
            guard rowWidth <= availableWidth + 0.1 else { continue }
            let inLastRow = count - (rows - 1) * columns
            let shortfall = columns - inLastRow
            if scale > bestScale + 1e-9
                || (abs(scale - bestScale) <= 1e-9 && (shortfall < bestShortfall
                    || (shortfall == bestShortfall && columns > bestColumns))) {
                bestScale = scale
                bestColumns = columns
                bestShortfall = shortfall
            }
        }
        return bestColumns
    }
}

// MARK: - Rules (single source of truth)

/// Gameplay pour rules: source must be non-empty and not already complete,
/// destination must have room and match (or be empty).
func legalPour(tubes: [TubeState], from: Int, to: Int) -> PourMove? {
    guard from != to,
          tubes.indices.contains(from), tubes.indices.contains(to) else { return nil }
    let src = tubes[from]
    let dst = tubes[to]
    guard !src.isEmpty, !src.isComplete, !dst.isFull, !dst.isComplete else { return nil }
    guard let color = src.topColor else { return nil }
    if let top = dst.topColor, top != color { return nil }
    let count = min(src.topRunLength, tubeCapacity - dst.segments.count)
    guard count > 0 else { return nil }
    return PourMove(from: from, to: to, color: color, count: count)
}

func applyPour(tubes: inout [TubeState], move: PourMove) {
    let moving = Array(tubes[move.from].segments.suffix(move.count))
    tubes[move.from].segments.removeLast(move.count)
    tubes[move.to].segments.append(contentsOf: moving)
}

func isSolved(_ tubes: [TubeState]) -> Bool {
    tubes.allSatisfy { $0.isEmpty || $0.isComplete }
}

/// Stars vs solver par (MATCH 2 — verified, not rebuilt): 3 stars at par,
/// 2 stars at up to 1.6x par, 1 star for any win. Undone moves don't count
/// (moves only ever grows on real pours); boosters are never moves.
func starsForMoves(_ moves: Int, par: Int) -> Int {
    if moves <= par { return 3 }
    if moves <= Int(Double(par) * 1.6) { return 2 }
    return 1
}

/// Find a complete legal solution before spending a booster. A partial search
/// is never used: preserving color counts alone does not prove solvability.
/// Hard node/depth limits bound work, including on a dead-ended player board.
/// Solver outcome with the exhaustion case named: a search that ran
/// out of budget has NOT proved the board dead, and must never be
/// reported as a dead end (the no-fail-state promise). Only
/// `.provenDead` — the whole reachable space searched within budget —
/// may light the "Stuck!" banner.
enum SolverResult {
    case solved([PourMove])
    case provenDead
    case exhausted
}

func magicPourSearch(_ tubes: [TubeState], nodeLimit: Int = 2_000,
                     depthLimit: Int = 128) -> SolverResult {
    guard nodeLimit > 0, depthLimit > 0, !isSolved(tubes),
          tubes.allSatisfy({ $0.segments.count <= tubeCapacity }) else { return .provenDead }
    let counts = Dictionary(grouping: tubes.flatMap(\.segments), by: { $0 })
    guard counts.values.allSatisfy({ $0.count % tubeCapacity == 0 }) else { return .provenDead }
    var visited = Set<[[Int]]>()
    var expanded = 0
    var exhausted = false

    func search(_ board: [TubeState], depth: Int) -> [PourMove]? {
        if isSolved(board) { return [] }
        guard depth < depthLimit, expanded < nodeLimit else {
            exhausted = true
            return nil
        }
        // Tube positions do not affect rules; canonicalization avoids exploring
        // permutations of empty tubes or simply moving a uniform stack.
        let key = board.map(\.segments).sorted { $0.lexicographicallyPrecedes($1) }
        guard visited.insert(key).inserted else { return nil }
        expanded += 1
        var candidates: [PourMove] = []
        for from in board.indices {
            for to in board.indices {
                if let move = legalPour(tubes: board, from: from, to: to) {
                    candidates.append(move)
                }
            }
        }
        func score(_ move: PourMove) -> Int {
            let destination = board[move.to]
            return (destination.segments.count + move.count == tubeCapacity ? 100 : 0)
                + (destination.isEmpty ? 0 : 10) + move.count
        }
        candidates.sort {
            if score($0) != score($1) { return score($0) > score($1) }
            if $0.from != $1.from { return $0.from < $1.from }
            return $0.to < $1.to
        }
        for move in candidates {
            guard expanded < nodeLimit else { exhausted = true; break }
            var next = board
            applyPour(tubes: &next, move: move)
            if let tail = search(next, depth: depth + 1) { return [move] + tail }
        }
        return nil
    }
    if let solution = search(tubes, depth: 0) { return .solved(solution) }
    return exhausted ? .exhausted : .provenDead
}

func magicPourSolution(_ tubes: [TubeState], nodeLimit: Int = 2_000,
                       depthLimit: Int = 128) -> [PourMove]? {
    if case .solved(let moves) = magicPourSearch(
        tubes, nodeLimit: nodeLimit, depthLimit: depthLimit) {
        return moves
    }
    return nil
}

/// Execute only the prefix ending at the first newly completed tube. The
/// unused suffix remains a proof that the resulting board can still be solved.
struct MagicPourPlan {
    let tubes: [TubeState]
    let moves: [PourMove]
}

func magicPourPlan(_ tubes: [TubeState]) -> MagicPourPlan? {
    guard let solution = magicPourSolution(tubes) else { return nil }
    var result = tubes
    var prefix: [PourMove] = []
    for move in solution {
        applyPour(tubes: &result, move: move)
        prefix.append(move)
        if result[move.to].isComplete { return MagicPourPlan(tubes: result, moves: prefix) }
    }
    return nil
}

func magicPourResult(_ tubes: [TubeState]) -> [TubeState]? { magicPourPlan(tubes)?.tubes }
