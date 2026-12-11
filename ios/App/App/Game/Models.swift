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

/// Landscape board geometry shared by GameView (production) and the
/// native geometry checks, so the tests call the real formula
/// instead of hand-mirroring it (r3 review D8: a mirror cannot fail
/// when production drifts — it previously encoded a double-
/// subtraction bug). Pure Foundation: no SwiftUI EdgeInsets, the
/// view passes its safe-area insets as plain values.
enum BoardGeometry {
    /// r7 review: 240pt was 27.5% of an 874pt window and the
    /// largest bright block; 168pt is 19.2% and the cabinet
    /// grows to ~80% of the frame.
    static let sidePanelWidth: CGFloat = 168
    static let hudHeight: CGFloat = 52

    /// The board's sub-rect in window (scene, y-up) coordinates.
    /// `safeSize` is the GeometryReader safe-area size; the cabinet
    /// spans from the window's leading edge to a small gap short of
    /// the panel, which sits flush at the trailing edge — reclaiming
    /// both safe-area wall strips (cabinet 698pt/79.9% of an 874pt
    /// window). Bottle content stays inside the frame stiles
    /// (BoardLayout insets its row), so nothing tappable sits under
    /// the camera cutout. Inset-free phones (SE) keep a 2pt gap:
    /// with an 8pt gap SE dense bottles would drop from 46pt to
    /// exactly the 45pt floor (r3 review: the old comment claimed
    /// the row would not fit — it fits, just smaller).
    /// `topReserve` shrinks the board from the top (the duplicate-
    /// color note reserves its strip instead of covering liquid).
    static func playRect(safeSize: CGSize, leadingInset: CGFloat,
                         trailingInset: CGFloat, bottomInset: CGFloat,
                         topReserve: CGFloat = 0) -> CGRect {
        let panelGap: CGFloat = (leadingInset + trailingInset) > 0 ? 8 : 2
        let windowWidth = safeSize.width + leadingInset + trailingInset
        let boardWidth = max(1, windowWidth - sidePanelWidth - panelGap)
        let boardHeight = max(1, safeSize.height - hudHeight - topReserve)
        return CGRect(x: 0, y: bottomInset,
                      width: boardWidth, height: boardHeight)
    }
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
        if playRect == nil {
            // Portrait is legacy (the game is landscape-locked), but the
            // layout must still fit: past 12 tubes 5 columns overflow a
            // 430pt-wide portrait rect, so dense boards drop to 4.
            // Byte-identical to the pre-landscape math.
            let availableWidth = max(1, rect.width - 40)
            let availableHeight = max(1, rect.height)
            let columns = count <= 4 ? count : (count <= 6 ? 3 : (count <= 8 ? 4 : (count <= 12 ? 5 : 4)))
            let rows = (count + columns - 1) / columns
            let horizontal = availableWidth / (CGFloat(columns) * 68 + CGFloat(columns - 1) * 20)
            let vertical = max(0.05, (availableHeight - CGFloat(rows) * 30)
                / (CGFloat(rows) * 184 + CGFloat(rows - 1) * 30))
            let scale = min(1, horizontal, vertical)
            let tubeWidth = 68 * scale
            let segH = 46 * scale
            width = tubeWidth
            segmentHeight = segH
            let gapX = max(20 * scale, 48 - tubeWidth)
            let gapY = 30 * scale
            let height = segH * CGFloat(tubeCapacity) + 30
            let gridHeight = CGFloat(rows) * height + CGFloat(rows - 1) * gapY
            let top = rect.midY + gridHeight / 2
            positions = (0..<count).map { index in
                let row = index / columns
                let column = index % columns
                let inRow = min(columns, count - row * columns)
                let rowWidth = CGFloat(inRow) * tubeWidth + CGFloat(inRow - 1) * gapX
                return CGPoint(x: rect.midX - rowWidth / 2 + CGFloat(column) * (tubeWidth + gapX) + tubeWidth / 2,
                               y: top - CGFloat(row) * (height + gapY) - height)
            }
            return
        }
        // Landscape (r2 review): width and height are decoupled. The
        // old single-scale model let the two-shelf height bind, so the
        // 45pt width floor pinned every dense bottle at 45pt however
        // wide the cabinet got — reclaiming the safe-area strips
        // bought segment height only, ~1pp of colour. Bottles are
        // now sized by the row they sit in: as wide as the cabinet
        // allows (capped at 64pt on dense rows, 84pt on sparse
        // rows of <= 6 columns so spare cabinet width becomes
        // bottle, not empty wood — r3 review D6; floored at 45pt
        // for the 44pt touch target + XCTest float margin), with
        // segment height from
        // the shelf height. The row insets 20pt each side so bottles
        // clear the frame stiles even though the cabinet itself now
        // runs edge to edge.
        let availableWidth = max(1, rect.width - 40)
        let availableHeight = max(1, rect.height - 16)
        let columns = Self.wideColumns(count: count, availableWidth: availableWidth,
                                       availableHeight: availableHeight)
        let rows = (count + columns - 1) / columns
        let tubeWidth = Self.landscapeWidth(columns: columns,
                                            availableWidth: availableWidth)
        let segH = Self.landscapeSegmentHeight(rows: rows,
                                               availableHeight: availableHeight)
        width = tubeWidth
        segmentHeight = segH
        let gapX = Self.landscapeGap(columns: columns,
                                     availableWidth: availableWidth,
                                     width: tubeWidth)
        let gapY: CGFloat = 28
        let height = segH * CGFloat(tubeCapacity) + 30
        let gridHeight = CGFloat(rows) * height + CGFloat(rows - 1) * gapY
        let top = rect.midY + gridHeight / 2
        positions = (0..<count).map { index in
            let row = index / columns
            let column = index % columns
            let inRow = min(columns, count - row * columns)
            let rowWidth = CGFloat(inRow) * tubeWidth + CGFloat(inRow - 1) * gapX
            return CGPoint(x: rect.midX - rowWidth / 2 + CGFloat(column) * (tubeWidth + gapX) + tubeWidth / 2,
                           y: top - CGFloat(row) * (height + gapY) - height)
        }
    }

    /// Minimum horizontal breathing room between landscape bottles.
    /// Centres land at least width+10 apart (>= 55pt at the 45pt
    /// floor), so 44pt+ touch targets never overlap. Spare width
    /// beyond the bottle cap widens the gap (up to 28pt) instead of
    /// pooling as empty wood at the cabinet edges (r3 review D6).
    private static let landscapeMinGap: CGFloat = 10

    private static func landscapeGap(columns: Int, availableWidth: CGFloat,
                                     width: CGFloat) -> CGFloat {
        guard columns > 1 else { return landscapeMinGap }
        let spare = availableWidth - CGFloat(columns) * width
        return min(28, max(landscapeMinGap, spare / CGFloat(columns - 1)))
    }

    private static func landscapeWidth(columns: Int, availableWidth: CGFloat) -> CGFloat {
        let perColumn = (availableWidth - CGFloat(columns - 1) * landscapeMinGap)
            / CGFloat(columns)
        // Sparse rows (<= 6 columns: every board up to 12 bottles)
        // may grow to 84pt; dense 7-column rows keep the 64pt cap
        // the thumbnail hierarchy was tuned at.
        let cap: CGFloat = columns <= 6 ? 84 : 64
        return min(cap, max(45, floor(perColumn)))
    }

    private static func landscapeSegmentHeight(rows: Int,
                                               availableHeight: CGFloat) -> CGFloat {
        // Each row reserves 30pt of neck/cork above the liquid and
        // 28pt between shelves (plank + clearance).
        let usable = availableHeight - CGFloat(rows) * 30
            - CGFloat(rows - 1) * 28
        return min(46, max(18, usable / (CGFloat(rows) * CGFloat(tubeCapacity))))
    }

    /// Wide-board column search: at most two shelves, and from 7
    /// bottles always two (the cabinet's composition — a single
    /// shelf of 9 reads as a counter, not the mock). Among legal
    /// column counts the one with the largest bottle area wins;
    /// ties break toward a balanced last row, then fewer columns
    /// (a centred, symmetric spread). A candidate whose floored
    /// 45pt bottles cannot fit the row is rejected outright.
    private static func wideColumns(count: Int, availableWidth: CGFloat,
                                    availableHeight: CGFloat) -> Int {
        guard count > 4 else { return count }
        var bestColumns = count
        var bestArea: CGFloat = -1
        var bestShortfall = Int.max
        for columns in 1...count {
            let rows = (count + columns - 1) / columns
            guard rows <= 2 else { continue }
            if count >= 7 && rows < 2 { continue }
            let w = landscapeWidth(columns: columns, availableWidth: availableWidth)
            let rowWidth = CGFloat(columns) * w
                + CGFloat(columns - 1) * landscapeGap(columns: columns,
                                                      availableWidth: availableWidth,
                                                      width: w)
            guard rowWidth <= availableWidth + 0.1 else { continue }
            let segH = landscapeSegmentHeight(rows: rows,
                                              availableHeight: availableHeight)
            let area = w * segH
            let inLastRow = count - (rows - 1) * columns
            let shortfall = columns - inLastRow
            if area > bestArea + 0.5
                || (abs(area - bestArea) <= 0.5 && (shortfall < bestShortfall
                    || (shortfall == bestShortfall && columns < bestColumns))) {
                bestArea = area
                bestColumns = columns
                bestShortfall = shortfall
            }
        }
        return bestColumns
    }

}

/// Shared SpriteKit z-order (r7 review D1): SpriteKit resolves
/// draw order by ACCUMULATED z, so bottle art children at z 5-14
/// render above a pip at 1.5 even though the bottle node is z 0.
/// One constant table both sides assert against, so the pip row
/// can never silently fall behind the glass again.
enum SceneZ {
    static let bottleLiquid: CGFloat = 5
    static let bottleGlass: CGFloat = 10
    static let bottleBaseBand: CGFloat = 11
    static let bottleMouth: CGFloat = 12
    static let bottleCork: CGFloat = 13
    static let bottleTag: CGFloat = 14
    /// Above every bottle part: pips cross the base line on
    /// two-shelf boards and must read as full circles.
    static let restorationPip: CGFloat = 15
}

/// Win-celebration transition contract (r6 D2 / r7 coverage):
/// the restoration payoff rebuilds BEFORE the overlay, and
/// unconditionally — gating it on needsLayout let the count
/// mutation disarm GameView's inequality fallback so the earned
/// piece never drew. Pure so the native checks can pin the
/// order for both motion modes.
enum WinPayoff {
    enum Step: Equatable { case celebrate, rebuildPayoff, overlay }
    static func steps(reduceMotion: Bool) -> [Step] {
        reduceMotion ? [.rebuildPayoff, .overlay]
                     : [.celebrate, .rebuildPayoff, .overlay]
    }
    static func shouldRebuildPayoff(needsLayout: Bool,
                                    countChanged: Bool) -> Bool { true }
}

/// Cabinet ornament placement (r4 reviews): the sign and plaque used
/// to sit on the cornice/base rails, where on dense boards ~51% of
/// the sign hid behind top-row necks and ~59% of the plaque behind
/// the bottom row. They now live in the one band that is clear of
/// every bottle silhouette on a two-shelf board — between the
/// bottom row's mouths and the top shelf's plank (23pt at dense
/// geometry) — side by side, lettered, present from level 1 in
/// aged form (restoration gilds them; it no longer conjures the
/// apothecary identity only after 55-75 levels). Garland leaves
/// hang only in the gaps between top-row necks. Pure geometry so
/// the native checks can assert clearance at every level.
struct CabinetOrnaments {
    let signRect: CGRect
    let plaqueRect: CGRect
    let corkRackRect: CGRect
    let herbRects: [CGRect]
    let garlandLeafCenters: [CGPoint]
    static let garlandLeafSize = CGSize(width: 11, height: 16)
    /// Restoration pip row (r6 review D1): pips sit on the base
    /// rail where bottom-row bottle bases overlap their top half
    /// on two-shelf boards, so they draw IN FRONT of bottle
    /// art (SceneZ: glass 10, base band 11, tag 14, pip 15).
    /// Geometry mirrors BoardScene exactly:
    /// first centre at playRect.minX + safeInset + 12, 17pt
    /// pitch, radius 4.5, centre frameBottom + 6 where
    /// frameBottom = playRect.minY + 2.
    static let pipZPosition: CGFloat = SceneZ.restorationPip
    static let pipRadius: CGFloat = 4.5
    static let pipPitch: CGFloat = 17
    static func pipCenters(playRect pr: CGRect, safeInset: CGFloat,
                           count: Int) -> [CGPoint] {
        (0..<count).map { i in
            CGPoint(x: pr.minX + safeInset + 12 + CGFloat(i) * pipPitch,
                    y: pr.minY + 8)
        }
    }

    /// Bottle silhouette as body + sampled shoulder slices + neck.
    /// The shoulder is the BottleNode quadratic dome (control at
    /// the body wall just below the neck base); each slice uses
    /// the curve's widest x in that slice, so the proxy covers the
    /// drawn glass (r5 review: the old body+neck proxy omitted
    /// the dome bulge and its comment claimed the opposite).
    static func silhouetteRects(layout: BoardLayout) -> [CGRect] {
        let w = layout.width
        let tubeH = layout.segmentHeight * CGFloat(tubeCapacity) + 30
        let neckBase = tubeH - 16
        let shoulder = neckBase - w * 0.34
        // Quadratic shoulder: P0 (w/2, shoulder), control
        // (w/2, neckBase - 0.04w), P1 (0.26w, neckBase).
        func shoulderHalfWidth(atY y: CGFloat) -> CGFloat {
            // Invert y(t) numerically; x(t) is monotonic in t.
            var lo: CGFloat = 0, hi: CGFloat = 1
            for _ in 0..<24 {
                let t = (lo + hi) / 2
                let yy = (1 - t) * (1 - t) * shoulder
                    + 2 * (1 - t) * t * (neckBase - w * 0.04)
                    + t * t * neckBase
                if yy < y { lo = t } else { hi = t }
            }
            let t = (lo + hi) / 2
            return (1 - t) * (1 - t) * (w / 2)
                + 2 * (1 - t) * t * (w / 2)
                + t * t * (w * 0.26)
        }
        let slices = 4
        let sliceH = (neckBase - shoulder) / CGFloat(slices)
        return layout.positions.flatMap { p -> [CGRect] in
            var rects = [CGRect(x: p.x - w / 2, y: p.y,
                                width: w, height: shoulder)]
            for i in 0..<slices {
                let y0 = shoulder + CGFloat(i) * sliceH
                // Widest at the slice bottom (curve narrows upward).
                let half = shoulderHalfWidth(atY: y0)
                rects.append(CGRect(x: p.x - half, y: p.y + y0,
                                    width: half * 2, height: sliceH))
            }
            rects.append(CGRect(x: p.x - w * 0.26, y: p.y + neckBase,
                                width: w * 0.52, height: tubeH - neckBase))
            return rects
        }
    }

    /// Herb bundle extents in the side margin strips (drawn in
    /// BoardScene.buildBackdropDressing at these rects; r5 review:
    /// bundles beside the lanterns crowded outer shoulders and
    /// were outside the clearance test).
    static func herbRects(playRect pr: CGRect) -> [CGRect] {
        let topY = pr.maxY - 30
        return [pr.minX + 1, pr.maxX - 16].map { x in
            CGRect(x: x, y: topY - 62, width: 15, height: 53)
        }
    }

    static func layout(playRect pr: CGRect, board: BoardLayout) -> CabinetOrnaments {
        let tubeH = board.segmentHeight * CGFloat(tubeCapacity) + 30
        let rowYs = Array(Set(board.positions.map { ($0.y * 10).rounded() / 10 }))
            .sorted()
        let band: CGRect
        if rowYs.count > 1, let bottomY = rowYs.first, let topY = rowYs.last {
            // Between bottom-row mouths and the top plank's top edge.
            let bandBottom = bottomY + tubeH + 1
            let bandTop = topY - 4
            band = CGRect(x: pr.minX, y: bandBottom,
                          width: pr.width, height: max(10, bandTop - bandBottom))
        } else if let rowY = rowYs.first {
            // Single shelf: the clear band above the bottles.
            let bandBottom = rowY + tubeH + 2
            band = CGRect(x: pr.minX, y: bandBottom, width: pr.width,
                          height: max(10, pr.maxY - 4 - bandBottom))
        } else {
            band = CGRect(x: pr.minX, y: pr.midY, width: pr.width, height: 22)
        }
        let height = min(22, band.height)
        let signW = min(190, pr.width * 0.32)
        let plaqueW = min(280, pr.width * 0.44)
        let gap: CGFloat = 16
        let totalW = signW + gap + plaqueW
        let startX = pr.midX - totalW / 2
        let y = band.midY - height / 2
        let sign = CGRect(x: startX, y: y, width: signW, height: height)
        let plaque = CGRect(x: startX + signW + gap, y: y,
                            width: plaqueW, height: height)
        // Cork rack in the band's right margin, height capped to
        // the band so it intersects neither row (r5 review).
        let rackH = min(32, band.height)
        let rack = CGRect(x: pr.maxX - 48, y: band.midY - rackH / 2,
                          width: 36, height: rackH)
        // Garland leaves only where they clear every neck: midpoints
        // between top-row centres, raised toward the neck where
        // the shoulder has narrowed.
        let topY = board.positions.map(\.y).max() ?? pr.minY
        let topCenters = board.positions
            .filter { abs($0.y - topY) < 1 }.map(\.x).sorted()
        var leafXs: [CGFloat] = []
        for pair in zip(topCenters, topCenters.dropFirst()) {
            leafXs.append((pair.0 + pair.1) / 2)
        }
        let leafY = topY + tubeH - 6
        let leaves = leafXs.sorted().map { CGPoint(x: $0, y: leafY) }
        return CabinetOrnaments(signRect: sign, plaqueRect: plaque,
                                corkRackRect: rack,
                                herbRects: herbRects(playRect: pr),
                                garlandLeafCenters: leaves)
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
    // A solved board is solved, never "proven dead" (r2 review D8):
    // a future caller without its own isSolved guard must not light
    // "Stuck!" on a win.
    if isSolved(tubes) { return .solved([]) }
    guard nodeLimit > 0, depthLimit > 0,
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
