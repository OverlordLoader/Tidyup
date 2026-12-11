import SpriteKit
import UIKit

/// SpriteKit playfield: renders bottles, pour animations, and celebrations.
/// The GameEngine owns rules and state; this scene owns the juice.
///
/// The board lives in the same apothecary as the startup (ChatGPT liquid
/// direction, Dec 9): cabinet-recess background, wooden shelves with
/// contact shadows, and code-drawn glossy bottles (BottleNode) with
/// continuous liquid — no purple gradient, no chip rendering.
final class BoardScene: SKScene {
    private weak var engine: GameEngine?
    private var tubeNodes: [BottleNode] = []
    private var visualTubes: [TubeState] = []
    private var eventQueue: [GameEvent] = []
    private var animating = false
    private var needsLayout = false
    var reduceMotion = false {
        didSet {
            if reduceMotion {
                children.filter { $0.name == "ambient" }.forEach { $0.removeFromParent() }
            } else if oldValue && view != nil { startAmbientMotes() }
        }
    }
    private let palette = Palette.all

    private var tubeW: CGFloat = 68
    private var segH: CGFloat = 46

    /// The board's sub-rect inside the scene, in scene (y-up) coordinates.
    /// Landscape: the play area left of the side panel, below the HUD.
    /// Nil keeps the old full-screen portrait layout.
    var playRect: CGRect?

    /// Restored cabinet pieces (0-10). The pieces themselves are
    /// drawn on the board, gated by count (r2 review: lanterns,
    /// herbs, knobs and trim used to render ungated from level 1,
    /// and six pieces were never drawn at all — the collection was
    /// a list, not a cabinet). Order matches CabinetRestoration:
    /// 1 knobs, 2 herbs, 3 lantern, 4 shelf trim, 5 cork rack,
    /// 6 garland, 7 glass doors, 8 brass plaque, 9 sign, 10 master.
    var restoredPieceCount: Int = 0

    /// Leading safe-area inset (Dynamic Island strip) in scene
    /// points. The cabinet frame reclaims the strip, but readable
    /// progress marks must not sit under the sensor housing
    /// (r5 review: pip column at pr.minX + 7).
    var safeAreaLeadingInset: CGFloat = 0 {
        didSet {
            guard safeAreaLeadingInset != oldValue, view != nil else { return }
            if animating { needsLayout = true } else { rebuildScene() }
        }
    }

    /// Live restoration count from persisted progress. The win
    /// event reaches the scene synchronously, before SwiftUI's
    /// onChange updates restoredPieceCount — pulling the count at
    /// rebuild time is what puts the payoff ahead of the overlay
    /// in reduce motion too (r5 review N2).
    var restorationCountProvider: (() -> Int)?

    private func hasPiece(_ index: Int) -> Bool { restoredPieceCount > index }

    /// Rebuild after restoration progress changes (win / replay),
    /// so newly earned pieces appear in the board frame at once.
    func refreshRestoration() {
        guard view != nil, !animating else { needsLayout = true; return }
        rebuildScene()
    }

    /// Re-lay out for a new play rect (rotation / safe-area change). A
    /// rebuild mid-animation waits for the queue to drain first.
    func updatePlayRect(_ rect: CGRect?) {
        guard rect != playRect else { return }
        playRect = rect
        guard view != nil else { return }
        if animating { needsLayout = true }
        else { rebuildScene() }
    }

    init(size: CGSize, engine: GameEngine) {
        self.engine = engine
        super.init(size: size)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func didMove(to view: SKView) {
        // Re-presentation mid-celebration must not removeAllActions
        // the pending overlay wait (r5 review residual).
        if animating { needsLayout = true; return }
        rebuildScene()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        guard view != nil else { return }
        if animating { needsLayout = true }
        else { rebuildScene() }
    }

    private func rebuildScene(cancelActions: Bool = true) {
        // The win sequence rebuilds mid-sequence to show the newly
        // restored piece before the overlay; cancelling actions
        // there would kill the sequence itself (busy never clears).
        if cancelActions { removeAllActions() }
        removeAllChildren()
        tubeNodes.removeAll()
        buildBackground()
        buildBoard()
        if let engine {
            visualTubes = engine.tubes
            renderAll()
        }
        if !reduceMotion { startAmbientMotes() }
    }

    /// Re-render after a Display setting changes (Color Assistance mode):
    /// same board, new look. No state change, no event.
    func refreshAppearance() {
        renderAll()
    }

    // MARK: - Background

    /// The apothecary recess: warm dark wood, plank seams, warm overhead
    /// light, shaded edges. The old purple gradient and colored glows are
    /// gone — the board lives in the same cabinet as the startup.
    private func buildBackground() {
        let theme = CabinetTheme.honeyOak
        let tex = NodeTextures.verticalGradient(top: UIColor(hex: theme.recessTop),
                                                bottom: UIColor(hex: theme.recessBottom))
        let bg = SKSpriteNode(texture: tex, size: CGSize(width: size.width, height: size.height + 2))
        bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
        bg.zPosition = -10
        addChild(bg)

        // Vertical plank seams in the recess wall.
        for i in 1..<6 {
            let seam = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.08),
                                    size: CGSize(width: 1.5, height: size.height))
            seam.position = CGPoint(x: size.width * CGFloat(i) / 6, y: size.height / 2)
            seam.zPosition = -9
            addChild(seam)
        }

        // Warm overhead light from the top center.
        let light = SKSpriteNode(texture: NodeTextures.glow, color: UIColor(hex: theme.warmLight),
                                 size: CGSize(width: size.width * 1.2, height: size.height * 0.9))
        light.colorBlendFactor = 1
        // Restoration warms the cabinet interior itself, not just
        // edge chrome (r4 review: central 70% pixel-identical
        // 0/10 -> 10/10 made the payoff thin).
        // Base level raised (r5 review: level-1 frame was a dark
        // box at thumbnail); restoration still warms it further.
        light.alpha = 0.34 + 0.012 * CGFloat(restoredPieceCount)
        light.position = CGPoint(x: size.width / 2, y: size.height * 0.92)
        light.zPosition = -9
        addChild(light)

        // Vignette: darken the top and bottom edges so the board sits forward.
        let topShade = SKSpriteNode(
            texture: NodeTextures.verticalGradient(
                top: UIColor.black.withAlphaComponent(0.18), bottom: .clear),
            size: CGSize(width: size.width, height: size.height * 0.22))
        topShade.position = CGPoint(x: size.width / 2, y: size.height - size.height * 0.11)
        topShade.zPosition = -9
        addChild(topShade)
        let bottomShade = SKSpriteNode(
            texture: NodeTextures.verticalGradient(
                top: .clear, bottom: UIColor.black.withAlphaComponent(0.18)),
            size: CGSize(width: size.width, height: size.height * 0.22))
        bottomShade.position = CGPoint(x: size.width / 2, y: size.height * 0.11)
        bottomShade.zPosition = -9
        addChild(bottomShade)

        buildBackdropDressing(theme: theme)
    }

    /// Apothecary dressing in the recess corners (code-drawn): brass
    /// lanterns with warm glow at the top corners, dried-herb bundles
    /// hanging beside them, and inset wall panels down the sides — so
    /// the frame reads as a workshop interior, not empty brown void.
    /// Everything sits at z -8.5, behind the cabinet frame and bottles,
    /// and hugs the play-rect edges so it never covers a bottle.
    private func buildBackdropDressing(theme: CabinetTheme) {
        let rect = playRect ?? CGRect(x: 0, y: 0, width: size.width, height: size.height)
        guard rect.width > 200, rect.height > 160 else { return }
        for side in [CGFloat(-1), CGFloat(1)] {
            let cornerX = side < 0 ? rect.minX + 44 : rect.maxX - 44
            let topY = rect.maxY - 30
            // Lanterns hang from level 1 (apothecary identity is
            // not gated behind 5 levels, r4 review) and glow dimly
            // from the start (r5 review: unlit sockets read as
            // fixtures, not lanterns); restoration piece 3 brings
            // them to full halo + bright core.
            // Lantern glow halo.
            let halo = SKSpriteNode(texture: NodeTextures.glow,
                                    color: UIColor(hex: theme.warmLight),
                                    size: CGSize(width: 160, height: 160))
            halo.colorBlendFactor = 1
            halo.alpha = hasPiece(2) ? 0.34 : 0.16
            halo.position = CGPoint(x: cornerX, y: topY - 16)
            halo.zPosition = -8.5
            addChild(halo)
            // Hanging cord + brass lantern body + lit core.
            let cord = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.5),
                                    size: CGSize(width: 2, height: 26))
            cord.position = CGPoint(x: cornerX, y: topY + 6)
            cord.zPosition = -8.5
            addChild(cord)
            let body = SKShapeNode(rect: CGRect(x: -11, y: -16, width: 22, height: 32),
                                   cornerRadius: 6)
            body.fillColor = UIColor(hex: theme.walnut).withAlphaComponent(0.9)
            body.strokeColor = UIColor(hex: theme.brass)
            body.lineWidth = 2
            body.position = CGPoint(x: cornerX, y: topY - 22)
            body.zPosition = -8.5
            addChild(body)
            let core = SKSpriteNode(texture: NodeTextures.softCircle,
                                    color: UIColor(hex: theme.warmLight),
                                    size: CGSize(width: 20, height: 26))
            core.colorBlendFactor = 1
            core.alpha = hasPiece(2) ? 0.95 : 0.58
            core.position = CGPoint(x: cornerX, y: topY - 22)
            core.zPosition = -8.4
            addChild(core)
            // Herb bundle (restoration piece 2): absent until earned.
            if hasPiece(1) {
            // Dried-herb bundle in the side margin strip, clear of
            // every bottle silhouette (r5 review: bundles beside
            // the lanterns crowded the outer top-row shoulders;
            // CabinetOrnaments.herbRects is the tested extent).
            let herbX = side < 0 ? rect.minX + 8.5 : rect.maxX - 8.5
            for i in -2...2 {
                let stem = SKSpriteNode(
                    color: UIColor(hex: theme.sage).withAlphaComponent(0.55),
                    size: CGSize(width: 2, height: 44))
                stem.position = CGPoint(x: herbX + CGFloat(i) * 2.2,
                                        y: topY - 34)
                stem.zRotation = CGFloat(i) * 0.08
                stem.zPosition = -8.5
                addChild(stem)
                let leaf = SKShapeNode(ellipseOf: CGSize(width: 5.5, height: 10))
                leaf.fillColor = UIColor(hex: theme.sage).withAlphaComponent(0.65)
                leaf.strokeColor = .clear
                leaf.position = CGPoint(x: herbX + CGFloat(i) * 3.2,
                                        y: topY - 52 - abs(CGFloat(i)) * 3)
                leaf.zRotation = CGFloat(i) * 0.22
                leaf.zPosition = -8.5
                addChild(leaf)
            }
            let tie = SKSpriteNode(color: UIColor(hex: theme.corkDark),
                                   size: CGSize(width: 12, height: 5))
            tie.position = CGPoint(x: herbX, y: topY - 14)
            tie.zPosition = -8.4
            addChild(tie)
            }
            // Inset wall panel down the side: a recessed rectangle with
            // a lighter inner bevel, like the mock's door panels.
            let panelX = side < 0 ? rect.minX + 20 : rect.maxX - 20
            let panelH = rect.height * 0.52
            let panel = SKShapeNode(
                rect: CGRect(x: -13, y: -panelH / 2, width: 26, height: panelH),
                cornerRadius: 8)
            panel.fillColor = UIColor(hex: theme.darkWalnut).withAlphaComponent(0.55)
            panel.strokeColor = UIColor(hex: theme.honeyOak).withAlphaComponent(0.20)
            panel.lineWidth = 2
            panel.position = CGPoint(x: panelX, y: rect.midY - rect.height * 0.08)
            panel.zPosition = -8.5
            addChild(panel)
        }
    }

    /// Warm dust motes drifting in the lantern light — the old ambient
    /// bubbles, re-tinted: smaller, fewer, fainter, and never inside a
    /// bottle (the file: avoid moving particles inside idle bottles).
    private func startAmbientMotes() {
        for _ in 0..<8 {
            let b = SKSpriteNode(texture: NodeTextures.softCircle,
                                 color: UIColor(hex: 0xFFD9A0),
                                 size: CGSize(width: 14, height: 14))
            b.colorBlendFactor = 1
            b.name = "ambient"
            b.alpha = 0.07
            b.position = CGPoint(x: CGFloat.random(in: 0...size.width),
                                 y: CGFloat.random(in: 0...size.height))
            b.zPosition = -8
            addChild(b)
            let drift = SKAction.sequence([
                .moveBy(x: CGFloat.random(in: -40...40),
                        y: CGFloat.random(in: 60...140),
                        duration: Double.random(in: 6...10)),
                .fadeAlpha(to: 0, duration: 1.0),
                .run { [weak b, weak self] in
                    b?.position = CGPoint(x: CGFloat.random(in: 0...(self?.size.width ?? 300)), y: -30)
                    b?.alpha = 0.07
                },
            ])
            b.run(.repeatForever(drift))
        }
    }

    // MARK: - Board layout

    private func buildBoard() {
        guard let engine else { return }
        let n = engine.tubes.count
        let layout = BoardLayout(size: size, count: n, playRect: playRect)
        let w = layout.width
        let s = layout.segmentHeight
        tubeW = w
        segH = s
        for i in 0..<n {
            let node = BottleNode(index: i, tubeW: w, segH: s)
            node.homePosition = layout.positions[i]
            node.zPosition = 0
            addChild(node)
            tubeNodes.append(node)
        }
        buildShelves(layout: layout, tubeWidth: w)
    }

    /// Wooden shelves with a visible top surface, a beveled front edge,
    /// a darker underside, a shadow cast on the wall, and a contact
    /// shadow under each bottle — so the bottles look like they rest on
    /// the shelf instead of floating in front of a background. The old
    /// planks were flat gradient rectangles with a single highlight.
    /// Contact shadows are static, per home position: they stay put when
    /// a bottle lifts to pour, which a shadow glued to the bottle would
    /// not (a deliberate deviation from the file's node hierarchy, where
    /// ContactShadowNode sits under BottleNode).
    /// zPosition -4..-1 keeps the shelves behind the bottles (z 0) so
    /// taps still land on bottles, and rebuildScene rebuilds them with
    /// the board.
    private func buildShelves(layout: BoardLayout, tubeWidth: CGFloat) {
        let theme = CabinetTheme.honeyOak
        let rows = Dictionary(grouping: layout.positions.enumerated(),
                              by: { round($0.element.y) })
        // Side stiles need the plank extremes across rows.
        var topPlankTop: CGFloat = -.greatestFiniteMagnitude
        var bottomPlankBottom: CGFloat = .greatestFiniteMagnitude
        for (_, rowPositions) in rows {
            guard let rowY = rowPositions.first?.element.y else { continue }
            let minX = (rowPositions.map(\.element.x).min() ?? 0) - tubeWidth / 2
            let maxX = (rowPositions.map(\.element.x).max() ?? 0) + tubeWidth / 2
            // The plank spans the cabinet, not just its bottles
            // (Claude #14): the old plank was exactly as wide as the
            // bottles on it and read as a floating board. Rows are
            // centered on playRect.midX (BoardLayout), so a playRect-wide
            // plank is centered too. Without a play rect (portrait
            // fallback) keep the bottle-span plank.
            let plankW: CGFloat
            let centerX: CGFloat
            if let pr = playRect, pr.width > 0 {
                plankW = pr.width
                centerX = pr.midX
            } else {
                plankW = maxX - minX + 20
                centerX = (minX + maxX) / 2
            }
            let plankTop = rowY - 3
            topPlankTop = max(topPlankTop, plankTop)
            bottomPlankBottom = min(bottomPlankBottom, plankTop - 14)
            // Shadow cast onto the cabinet wall, behind and below the plank.
            let wallShadow = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.25),
                                          size: CGSize(width: plankW + 6, height: 10))
            wallShadow.position = CGPoint(x: centerX, y: plankTop - 16)
            wallShadow.zPosition = -4
            addChild(wallShadow)
            // Top surface: honey-oak, so the bottles read as sitting ON it.
            let top = SKSpriteNode(
                texture: NodeTextures.verticalGradient(
                    top: UIColor(hex: theme.honeyOak), bottom: UIColor(hex: theme.shelfTop)),
                size: CGSize(width: plankW, height: 7))
            top.position = CGPoint(x: centerX, y: plankTop - 3.5)
            top.zPosition = -2
            addChild(top)
            // Beveled front edge: a bright line along the plank's front top.
            let edge = SKSpriteNode(
                color: UIColor(white: 1, alpha: 0.35),
                size: CGSize(width: plankW, height: 1.5))
            edge.position = CGPoint(x: centerX, y: plankTop - 0.75)
            edge.zPosition = -1
            addChild(edge)
            // Shelf Trim (restoration piece 4): honey-oak trim strip
            // along the plank's front face, absent until earned.
            if hasPiece(3) {
                let trim = SKSpriteNode(
                    texture: NodeTextures.verticalGradient(
                        top: UIColor(hex: theme.honeyOak),
                        bottom: UIColor(hex: theme.shelfBottom)),
                    size: CGSize(width: plankW, height: 4))
                trim.position = CGPoint(x: centerX, y: plankTop - 9)
                trim.zPosition = -1.5
                addChild(trim)
            }
            // Darker underside.
            let under = SKSpriteNode(
                texture: NodeTextures.verticalGradient(
                    top: UIColor(hex: theme.shelfBottom), bottom: UIColor(hex: theme.darkWalnut)),
                size: CGSize(width: plankW, height: 7))
            under.position = CGPoint(x: centerX, y: plankTop - 10.5)
            under.zPosition = -2
            addChild(under)
            // Contact shadow under each bottle, on the shelf top.
            // Named per bottle (Claude #21) so the completion glow can
            // find the shadow under a finished bottle.
            for (i, pos) in rowPositions {
                let shadow = SKSpriteNode(texture: NodeTextures.softCircle, color: .black,
                                          size: CGSize(width: tubeWidth * 0.9, height: 10))
                shadow.colorBlendFactor = 1
                shadow.alpha = 0.45
                shadow.name = "shelf-glow-\(i)"
                shadow.position = CGPoint(x: pos.x, y: plankTop - 4)
                shadow.zPosition = -1
                addChild(shadow)
            }
        }
        // Cabinet frame wrapping BOTH shelves as one piece of
        // furniture (the mock): full-height side stiles with inset
        // panels and brass knobs, a cornice rail over the top shelf,
        // and a base rail under the bottom plank. The old stiles only
        // spanned plank-to-plank, so the top shelf floated on its
        // plank with open recess above it. Without a play rect there
        // is no frame to span (portrait fallback).
        if let pr = playRect, topPlankTop > bottomPlankBottom {
            let bottleH = segH * CGFloat(tubeCapacity) + 30
            let topBottleTop = (layout.positions.map(\.y).max() ?? topPlankTop) + bottleH
            // Lanterns hang from the play rect (body top at
            // pr.maxY - 36, see buildBackdropDressing): on sparse
            // single-row boards a bottle-derived frameTop put the
            // cornice rail straight through them (r3 review D1,
            // levels 1-12). Pin the cornice above the lanterns.
            let lanternTopY = pr.maxY - 36
            let frameTop = min(pr.maxY - 4,
                               max(topBottleTop + 16, lanternTopY + 12))
            // Cabinet bottom aligns with the side panel's bottom
            // (both end at the play rect's lower edge); a bottle-
            // derived bottom floated ~30pt above it on sparse
            // boards (r3 review residual).
            let frameBottom = pr.minY + 2
            guard frameTop > frameBottom else { return }
            let frameH = frameTop - frameBottom
            let frameMidY = (frameTop + frameBottom) / 2
            for sx in [pr.minX + 7, pr.maxX - 7] {
                let stile = SKSpriteNode(
                    texture: NodeTextures.verticalGradient(
                        top: UIColor(hex: theme.walnut), bottom: UIColor(hex: theme.darkWalnut)),
                    size: CGSize(width: 14, height: frameH))
                stile.position = CGPoint(x: sx, y: frameMidY)
                stile.zPosition = -3
                addChild(stile)
                // Inset door panel on the stile.
                let insetPanel = SKShapeNode(
                    rect: CGRect(x: -4.5, y: -frameH * 0.36,
                                 width: 9, height: frameH * 0.72),
                    cornerRadius: 4)
                insetPanel.fillColor = UIColor(hex: theme.darkWalnut)
                    .withAlphaComponent(0.65)
                insetPanel.strokeColor = UIColor(hex: theme.honeyOak)
                    .withAlphaComponent(0.4)
                insetPanel.lineWidth = 1.5
                insetPanel.position = CGPoint(x: sx, y: frameMidY)
                insetPanel.zPosition = -2.5
                addChild(insetPanel)
                // Glass Doors (restoration piece 7): a clear pane
                // with a diagonal sheen over the scuffed inset panel.
                if hasPiece(6) {
                    let pane = SKShapeNode(
                        rect: CGRect(x: -4.5, y: -frameH * 0.36,
                                     width: 9, height: frameH * 0.72),
                        cornerRadius: 4)
                    pane.fillColor = UIColor(hex: 0xBFD9E8).withAlphaComponent(0.16)
                    pane.strokeColor = UIColor(white: 1, alpha: 0.35)
                    pane.lineWidth = 1
                    pane.position = CGPoint(x: sx, y: frameMidY)
                    pane.zPosition = -2.45
                    addChild(pane)
                }
                // Brass Knobs (restoration piece 1): absent until
                // the first completed level earns them.
                guard hasPiece(0) else { continue }
                let knob = SKShapeNode(circleOfRadius: 4.5)
                knob.fillColor = UIColor(hex: theme.brassLight)
                knob.strokeColor = UIColor(hex: theme.brassDark)
                knob.lineWidth = 1
                // Near the stile top: frameMidY put the knob on
                // top of the restoration pip column (same x).
                knob.position = CGPoint(x: sx, y: frameTop - 24)
                knob.zPosition = -2.4
                addChild(knob)
            }
            // Restoration pips: a horizontal brass row on the base
            // rail, starting clear of the leading safe-area strip
            // (r5 review: the old left-stile column sat at
            // pr.minX + 7, inside the 62pt Dynamic Island inset —
            // the sensor housing ate the middle of the column on
            // glass). r6 review D1: the rail is NOT below every
            // bottle — on two-shelf boards the bottom-row bases
            // cover the top half of each pip. SpriteKit z is
            // accumulated (r7 D1): bottle art is z 5-14, so the
            // old pip z=1.5 was still behind the glass. Pips now
            // draw at SceneZ.restorationPip (15), in FRONT,
            // bases (z = CabinetOrnaments.pipZPosition) so the
            // full row reads at every density; geometry + z are
            // asserted in the native clearance matrix.
            let pipCount = CabinetRestoration.pieces.count
            let pipCenters = CabinetOrnaments.pipCenters(
                playRect: pr, safeInset: safeAreaLeadingInset, count: pipCount)
            for i in 0..<pipCount {
                let pip = SKShapeNode(circleOfRadius: CabinetOrnaments.pipRadius)
                let restored = i < restoredPieceCount
                pip.fillColor = restored
                    ? UIColor(hex: theme.brassLight)
                    : UIColor(white: 1, alpha: 0.38)
                pip.strokeColor = restored
                    ? UIColor(hex: theme.brassDark)
                    : UIColor(white: 1, alpha: 0.45)
                pip.lineWidth = 1
                pip.position = pipCenters[i]
                pip.zPosition = CabinetOrnaments.pipZPosition
                addChild(pip)
            }
            // Cornice rail over the top shelf + base rail under the
            // bottom plank, each with a honey-oak top edge line.
            for railY in [frameTop - 6, frameBottom + 6] {
                let rail = SKSpriteNode(
                    texture: NodeTextures.verticalGradient(
                        top: UIColor(hex: theme.shelfTop),
                        bottom: UIColor(hex: theme.darkWalnut)),
                    size: CGSize(width: pr.width, height: 12))
                rail.position = CGPoint(x: pr.midX, y: railY)
                rail.zPosition = -3
                addChild(rail)
                let edge = SKSpriteNode(
                    color: UIColor(white: 1, alpha: 0.30),
                    size: CGSize(width: pr.width, height: 1.5))
                edge.position = CGPoint(x: pr.midX, y: railY + 5.25)
                edge.zPosition = -2.5
                addChild(edge)
            }
            buildRestorationPieces(theme: theme, rect: pr, layout: layout,
                                   frameTop: frameTop, frameBottom: frameBottom,
                                   frameMidY: frameMidY, frameH: frameH)
        }
    }

    /// Cabinet ornaments. Sign, plaque and lanterns are present
    /// from level 1 in aged form — the apothecary identity a new
    /// player screenshots (r4 reviews: the only thumbnail-surviving
    /// theme was gated behind 55-75 levels, so first-run was a bare
    /// dark cabinet). Restoration pieces 8/9 gild them. Placement
    /// comes from CabinetOrnaments: the clear band between shelves,
    /// never behind a neck or liquid column at dense levels.
    private func buildRestorationPieces(theme: CabinetTheme, rect pr: CGRect,
                                        layout: BoardLayout,
                                        frameTop: CGFloat, frameBottom: CGFloat,
                                        frameMidY: CGFloat, frameH: CGFloat) {
        let ornaments = CabinetOrnaments.layout(playRect: pr, board: layout)
        // Lettered sign: carved lettering, not brass dots.
        do {
            let r = ornaments.signRect
            let gilded = hasPiece(8)
            let sign = SKShapeNode(rect: CGRect(x: -r.width / 2, y: -r.height / 2,
                                                width: r.width, height: r.height),
                                   cornerRadius: 5)
            sign.fillColor = UIColor(hex: theme.signTop)
                .withAlphaComponent(gilded ? 1 : 0.82)
            sign.strokeColor = UIColor(hex: gilded ? theme.brassLight : theme.brassDark)
            sign.lineWidth = 2
            sign.position = CGPoint(x: r.midX, y: r.midY)
            sign.zPosition = -0.8
            addChild(sign)
            let label = SKLabelNode(fontNamed: "Georgia-Bold")
            label.text = "APOTHECARY"
            label.fontSize = min(15, r.height * 0.62)
            label.fontColor = UIColor(hex: gilded ? theme.brassLight : 0xD8BC84)
            label.verticalAlignmentMode = .center
            label.horizontalAlignmentMode = .center
            label.position = sign.position
            label.zPosition = -0.75
            addChild(label)
        }
        // Engraved plaque beside the sign, same clear band.
        do {
            let r = ornaments.plaqueRect
            let polished = hasPiece(7)
            let plaque = SKShapeNode(rect: CGRect(x: -r.width / 2, y: -r.height / 2,
                                                  width: r.width, height: r.height),
                                     cornerRadius: 5)
            plaque.fillColor = UIColor(hex: polished ? theme.brassMid : theme.brassDark)
                .withAlphaComponent(polished ? 1 : 0.75)
            plaque.strokeColor = UIColor(hex: theme.brassDark)
            plaque.lineWidth = 2
            plaque.position = CGPoint(x: r.midX, y: r.midY)
            plaque.zPosition = -0.8
            addChild(plaque)
            let label = SKLabelNode(fontNamed: "Georgia-Bold")
            label.text = "✦ FINE ELIXIRS ✦"
            label.fontSize = min(13, r.height * 0.55)
            label.fontColor = UIColor(hex: polished ? 0x5A3A10 : 0xE7D0A2)
            label.verticalAlignmentMode = .center
            label.horizontalAlignmentMode = .center
            label.position = plaque.position
            label.zPosition = -0.75
            addChild(label)
            for dx in [-(r.width / 2 - 10), r.width / 2 - 10] {
                let rivet = SKShapeNode(circleOfRadius: 2.5)
                rivet.fillColor = UIColor(hex: theme.brassDark)
                rivet.strokeColor = .clear
                rivet.position = CGPoint(x: r.midX + dx, y: r.midY)
                rivet.zPosition = -0.75
                addChild(rivet)
            }
        }
        // Cork Rack (piece 5): in the clear band's right margin on
        // two-shelf boards (the old bottom-right spot overlapped the
        // last bottom bottle at dense levels).
        if hasPiece(4) {
            // Rect from CabinetOrnaments: height capped to the
            // clear band (the old fixed 32pt rack in a 23pt band
            // intersected both rows at dense geometry, r5 review).
            let rackRect = ornaments.corkRackRect
            let rackX = rackRect.midX
            let rackY = rackRect.midY
            let rack = SKShapeNode(rect: CGRect(x: -rackRect.width / 2,
                                                y: -rackRect.height / 2,
                                                width: rackRect.width,
                                                height: rackRect.height),
                                   cornerRadius: 4)
            rack.fillColor = UIColor(hex: theme.darkWalnut).withAlphaComponent(0.85)
            rack.strokeColor = UIColor(hex: theme.honeyOak).withAlphaComponent(0.6)
            rack.lineWidth = 1.5
            rack.position = CGPoint(x: rackX, y: rackY)
            rack.zPosition = -0.85
            addChild(rack)
            for row in 0..<2 {
                for col in 0..<3 {
                    let cork = SKShapeNode(circleOfRadius: min(4.5, rackRect.height * 0.18))
                    cork.fillColor = UIColor(hex: theme.corkLight)
                    cork.strokeColor = UIColor(hex: theme.corkDark)
                    cork.lineWidth = 1
                    cork.position = CGPoint(x: rackX - 11 + CGFloat(col) * 11,
                                            y: rackY + (row == 0 ? -1 : 1) * rackRect.height * 0.24)
                    cork.zPosition = -0.8
                    addChild(cork)
                }
            }
        }
        // Garland (piece 6): leaves only in the gaps between
        // top-row necks (CabinetOrnaments), denser fill than the
        // old 15-leaf dotted line across the neck band.
        if hasPiece(5) {
            for center in ornaments.garlandLeafCenters {
                for dx in [CGFloat(-3.6), CGFloat(3.6)] {
                    let leaf = SKShapeNode(ellipseOf: CabinetOrnaments.garlandLeafSize)
                    leaf.fillColor = UIColor(hex: theme.sage).withAlphaComponent(0.9)
                    leaf.strokeColor = .clear
                    leaf.position = CGPoint(x: center.x + dx, y: center.y)
                    leaf.zRotation = dx < 0 ? -0.5 : 0.5
                    leaf.zPosition = -2.2
                    addChild(leaf)
                }
            }
        }
        // Master Cabinet (piece 10): gilt edges on both rails and a
        // warm glow across the whole cabinet — the finished piece.
        if hasPiece(9) {
            for railY in [frameTop - 6, frameBottom + 6] {
                let gilt = SKSpriteNode(color: UIColor(hex: theme.brassLight),
                                        size: CGSize(width: pr.width, height: 2))
                gilt.alpha = 0.9
                gilt.position = CGPoint(x: pr.midX, y: railY + 5)
                gilt.zPosition = -2.2
                addChild(gilt)
            }
            let glow = SKSpriteNode(texture: NodeTextures.glow,
                                    color: UIColor(hex: theme.warmLight),
                                    size: CGSize(width: pr.width, height: frameH))
            glow.colorBlendFactor = 1
            glow.alpha = 0.14
            glow.position = CGPoint(x: pr.midX, y: frameMidY)
            glow.zPosition = -2.6
            addChild(glow)
        }
    }

    private func renderAll() {
        for (i, node) in tubeNodes.enumerated() where i < visualTubes.count {
            node.render(visualTubes[i], palette: palette)
            node.setCorked(visualTubes[i].isComplete, animate: false)
            setPersistentShelfGlow(under: i, complete: visualTubes[i].isComplete)
            node.setSelected(engine?.selected == i)
            node.setHinted(engine?.hintMove?.from == i || engine?.hintMove?.to == i)
            node.setScale(1.0)
            node.zRotation = 0
        }
    }

    /// Permanent soft gold glow on the shelf under a finished bottle
    /// (the transient completion halo fades; this one stays, so the
    /// finished set reads at a glance). Keyed by bottle index and
    /// re-asserted from the model on every render, so Undo removes it.
    private func setPersistentShelfGlow(under index: Int, complete: Bool) {
        let name = "shelf-complete-glow-\(index)"
        if !complete {
            childNode(withName: name)?.removeFromParent()
            return
        }
        guard childNode(withName: name) == nil,
              let shadow = childNode(withName: "shelf-glow-\(index)") else { return }
        let glow = SKSpriteNode(
            texture: NodeTextures.softCircle,
            color: UIColor(hex: CabinetTheme.honeyOak.warmLight),
            size: CGSize(width: tubeW * 1.7, height: 34))
        glow.colorBlendFactor = 1
        glow.alpha = 0.38
        glow.name = name
        glow.position = shadow.position
        glow.zPosition = -0.5
        addChild(glow)
    }

    // MARK: - Input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let engine, let touch = touches.first else { return }
        let p = touch.location(in: self)
        var node: SKNode? = atPoint(p)
        while let n = node, !(n is BottleNode) { node = n.parent }
        if let bottle = node as? BottleNode {
            engine.tapTube(bottle.index)
        }
    }

    // MARK: - Event queue

    /// Serializes animations so pour -> complete -> win always play in order.
    func handle(_ event: GameEvent) {
        eventQueue.append(event)
        pump()
    }

    private func pump() {
        guard !animating, let event = eventQueue.first else { return }
        eventQueue.removeFirst()
        animating = true
        if reduceMotion {
            if let engine { visualTubes = engine.tubes }
            switch event {
            case .tubesChanged:
                rebuildScene()
            case .hintChanged, .stateRestored:
                renderAll()
            default:
                renderAll()
            }
            switch event {
            case .selected(let index):
                tubeNodes[index].setSelected(true)
                SoundManager.shared.play(.click)
            case .levelWon:
                SoundManager.shared.play(.win)
                // Show the restoration rebuild before the overlay
                // scrim covers it (r3 review R4), even in reduce
                // motion: rebuild now, overlay after a beat.
                // D-R1 (r4 review): `animating` must stay true across
                // the whole wait — the old path called done() after
                // 0.01s, so a rebuildScene() in the 0.79s window
                // removeAllActions()d the pending celebration and
                // stranded a won board with no overlay. done() now
                // runs only after celebrationFinished(), and the
                // rebuild is unconditional so the payoff never
                // depends on needsLayout winning a race.
                // Pull the live count first: this event arrives
                // synchronously inside the pour, before SwiftUI's
                // onChange updates restoredPieceCount, so rebuilding
                // with the stored count drew the OLD cabinet and the
                // payoff landed with the overlay (r5 review N2).
                if let provider = restorationCountProvider {
                    restoredPieceCount = provider()
                }
                needsLayout = false
                rebuildScene(cancelActions: false)
                run(.wait(forDuration: 0.8)) { [weak self] in
                    guard let self else { return }
                    self.engine?.celebrationFinished()
                    self.done()
                }
                return
            case .tubeCompleted:
                SoundManager.shared.play(.complete)
            case .illegal:
                SoundManager.shared.play(.error)
                Haptics.error()
                announceIllegalPour()
            default: break
            }
            // Do not synchronously unlock during the engine's event sequence.
            run(.wait(forDuration: 0.01)) { self.done() }
            return
        }
        switch event {
        case .selected(let i):
            animateSelect(i, selected: true) { self.done() }
        case .deselected(let i):
            animateSelect(i, selected: false) { self.done() }
        case .pour(let move):
            animatePour(move) { self.done() }
        case .tubeCompleted(let i):
            animateComplete(i) { self.done() }
        case .levelWon(let stars):
            animateWin(stars: stars) { self.done() }
        case .illegal(let i):
            animateIllegal(i) { self.done() }
        case .stateRestored:
            if let engine { visualTubes = engine.tubes }
            renderAll()
            done()
        case .tubesChanged:
            // Tube count changed: rebuild the nodes, then render.
            rebuildScene()
            done()
        case .hintChanged:
            renderAll()
            done()
        }
    }

    private func done() {
        animating = false
        if eventQueue.isEmpty {
            engine?.setBusy(false)
            if needsLayout {
                needsLayout = false
                rebuildScene()
            }
        } else {
            pump()
        }
    }

    // MARK: - Animations

    private func animateSelect(_ index: Int, selected: Bool, completion: @escaping () -> Void) {
        guard index < tubeNodes.count else { completion(); return }
        if selected {
            SoundManager.shared.play(.click)
            Haptics.select()
        } else {
            SoundManager.shared.play(.click)
            Haptics.tap()
        }
        tubeNodes[index].setSelected(selected)
        run(.wait(forDuration: 0.20), completion: completion)
    }

    /// One transfer via PourAnimator: lift, move+tilt, continuous stream
    /// with both volumes moving, return, settle. The engine already
    /// committed the move to the model, and Magic Pour can queue several
    /// legal moves before animation starts — so this event's before/after
    /// states come from the visualTubes shadow, not the engine's final
    /// board. The shadow advances to the after-state up front, so a
    /// resize mid-pour rebuilds from the committed board.
    private func animatePour(_ move: PourMove, completion: @escaping () -> Void) {
        guard move.from < tubeNodes.count, move.to < tubeNodes.count else { completion(); return }
        let fromNode = tubeNodes[move.from]
        let toNode = tubeNodes[move.to]
        let sourceBefore = visualTubes[move.from]
        let targetBefore = visualTubes[move.to]
        var sourceAfter = sourceBefore
        sourceAfter.segments.removeLast(move.count)
        var targetAfter = targetBefore
        targetAfter.segments.append(contentsOf: repeatElement(move.color, count: move.count))
        visualTubes[move.from] = sourceAfter
        visualTubes[move.to] = targetAfter
        let animator = PourAnimator(scene: self)
        animator.run(move: move, from: fromNode, to: toNode,
                     sourceBefore: sourceBefore, targetBefore: targetBefore,
                     sourceAfter: sourceAfter, targetAfter: targetAfter,
                     palette: palette, completion: completion)
    }

    /// Restrained completion: cork pops in, 2-3 gold sparkles, gentle
    /// cork sound, subtle haptic. The old 30-particle burst + 1.10 scale
    /// pop is gone (see CompletionEffect).
    private func animateComplete(_ index: Int, completion: @escaping () -> Void) {
        guard index < tubeNodes.count else { completion(); return }
        CompletionEffect.play(on: tubeNodes[index], palette: palette)
        glowShelf(under: index)
        run(.wait(forDuration: 0.4), completion: completion)
    }

    /// Subtle shelf glow under the completed bottle (Claude #21): a
    /// soft gold halo on the bottle's named contact shadow, fading out
    /// over ~2s. Ship cork + chime + shelf glow only — label and
    /// shimmer are settings-gated, not default (Claude D4).
    /// Strengthened slightly (alpha 0.65, hold 0.8s) after the first
    /// proof still showed no halo: the old 0.5/0.35s glow was too faint
    /// to read in a still.
    private func glowShelf(under index: Int) {
        guard let shadow = childNode(withName: "shelf-glow-\(index)") as? SKSpriteNode else { return }
        let glow = SKSpriteNode(texture: NodeTextures.softCircle,
                                color: UIColor(hex: CabinetTheme.honeyOak.warmLight),
                                size: CGSize(width: tubeW * 1.8, height: 36))
        glow.colorBlendFactor = 1
        glow.alpha = 0
        glow.position = shadow.position
        glow.zPosition = -0.5
        addChild(glow)
        glow.run(.sequence([
            .fadeAlpha(to: 0.65, duration: 0.25),
            .wait(forDuration: 0.8),
            .fadeAlpha(to: 0, duration: 0.5),
            .removeFromParent(),
        ]))
    }

    private func animateIllegal(_ index: Int, completion: @escaping () -> Void) {
        guard index < tubeNodes.count else { completion(); return }
        SoundManager.shared.play(.error)
        Haptics.error()
        announceIllegalPour()
        tubeNodes[index].shake()
        run(.wait(forDuration: 0.32), completion: completion)
    }

    private func announceIllegalPour() {
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement,
                                 argument: "That pour isn't possible. Choose a matching color or an empty tube.")
        }
    }

    private func animateWin(stars: Int, completion: @escaping () -> Void) {
        SoundManager.shared.play(.win)
        Haptics.win()
        let e = SKEmitterNode()
        e.particleTexture = NodeTextures.softCircle
        e.numParticlesToEmit = 160
        e.particleBirthRate = 90
        e.particleLifetime = 2.6
        e.particleLifetimeRange = 0.8
        e.particlePositionRange = CGVector(dx: size.width, dy: 10)
        e.position = CGPoint(x: size.width / 2, y: size.height + 20)
        e.emissionAngle = -.pi / 2
        e.emissionAngleRange = 0.35
        e.particleSpeed = 240
        e.particleSpeedRange = 120
        e.yAcceleration = -260
        e.particleScale = 0.45
        e.particleScaleRange = 0.25
        e.particleAlpha = 1
        e.particleAlphaSpeed = -0.25
        e.particleRotationSpeed = 3
        e.particleRotationRange = 6
        let colors = palette.map { $0.skColor }
        e.particleColorSequence = SKKeyframeSequence(
            keyframeValues: colors,
            times: colors.indices.map { NSNumber(value: Double($0) / Double(max(colors.count - 1, 1))) })
        e.zPosition = 60
        addChild(e)
        // Celebration first, then the restoration payoff, then the
        // overlay (r3 review R4: the cabinet used to transform
        // underneath the win scrim because the rebuild drained in
        // done(), after the overlay was already up). Confetti
        // 0.8s, rebuild with the new piece visible 0.8s, overlay.
        run(.sequence([
            .wait(forDuration: 0.8),
            .run { [weak self] in
                guard let self else { return }
                if let provider = self.restorationCountProvider {
                    self.restoredPieceCount = provider()
                }
                // Unconditional, like the reduce-motion twin (r6
                // review D2): mutating the count then bailing on
                // needsLayout also disarmed GameView's
                // inequality-gated fallback, so the earned piece
                // could never draw that celebration.
                self.needsLayout = false
                self.rebuildScene(cancelActions: false)
            },
            .wait(forDuration: 0.8),
            .run { [weak self] in self?.engine?.celebrationFinished() },
            .wait(forDuration: 0.8),
            .run { e.removeFromParent() },
        ]), completion: completion)
    }
}
