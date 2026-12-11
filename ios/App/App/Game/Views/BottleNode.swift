import SpriteKit
import UIKit

// MARK: - Procedural textures

/// All textures are generated in code: no image assets needed.
/// (Moved from TubeNode.swift, which BottleNode replaces.)
enum NodeTextures {
    /// Soft radial white circle: glows, droplets, particles, ambient bubbles.
    static let softCircle: SKTexture = {
        let s: CGFloat = 64
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: s, height: s))
        let img = renderer.image { ctx in
            let c = ctx.cgContext
            let colors = [UIColor(white: 1, alpha: 1).cgColor,
                          UIColor(white: 1, alpha: 0).cgColor]
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: [0, 1]) else { return }
            c.drawRadialGradient(grad,
                                 startCenter: CGPoint(x: s / 2, y: s / 2), startRadius: 0,
                                 endCenter: CGPoint(x: s / 2, y: s / 2), endRadius: s / 2,
                                 options: [])
        }
        return SKTexture(image: img)
    }()

    static let glow: SKTexture = softCircle

    /// Vertical gradient texture, stretched to fill the background.
    static func verticalGradient(top: UIColor, bottom: UIColor, height: Int = 64) -> SKTexture {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: height))
        let img = renderer.image { ctx in
            let c = ctx.cgContext
            let colors = [top.cgColor, bottom.cgColor]
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: [0, 1]) else { return }
            c.drawLinearGradient(grad,
                                 start: CGPoint(x: 0, y: 0),
                                 end: CGPoint(x: 0, y: CGFloat(height)),
                                 options: [])
        }
        return SKTexture(image: img)
    }

    /// Horizontal gradient texture: cylindrical shading across a liquid
    /// column (dark edge, bright core, dark edge) so a band reads as a
    /// glossy volume at thumbnail size, not a flat pastel stripe.
    static func horizontalGradient(stops: [(UIColor, CGFloat)], width: Int = 64) -> SKTexture {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: 2))
        let img = renderer.image { ctx in
            let c = ctx.cgContext
            let colors = stops.map { $0.0.cgColor }
            let locations = stops.map { $0.1 }
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: locations) else { return }
            c.drawLinearGradient(grad,
                                 start: CGPoint(x: 0, y: 0),
                                 end: CGPoint(x: CGFloat(width), y: 0),
                                 options: [])
        }
        return SKTexture(image: img)
    }
}

// MARK: - Liquid renderer

/// Builds the continuous-liquid content of a bottle from color runs.
/// A run is one uninterrupted volume: adjacent same-color units merge
/// into ONE band with no gaps and no seams — the old per-unit chips are
/// gone in standard mode. Runs carry fractional heights so the pour
/// animator can drain/fill a bottle continuously. The glass interior
/// (the crop mask in BottleNode) rounds the liquid's bottom corners, so
/// runs are plain rects; only the top surface gets a meniscus.
enum LiquidRenderer {
    /// One contiguous color run, bottom -> top.
    struct Run {
        let colorId: Int
        /// Height in units; fractional during a pour transfer.
        var units: CGFloat
    }

    /// Runs for a discrete tube state: consecutive same-color segments merge.
    static func runs(for tube: TubeState) -> [Run] {
        var runs: [Run] = []
        for id in tube.segments {
            if runs.last?.colorId == id {
                runs[runs.count - 1].units += 1
            } else {
                runs.append(Run(colorId: id, units: 1))
            }
        }
        return runs
    }

    /// Merge adjacent same-color runs (the pour animator builds its
    /// fractional runs from two sides that can meet on one color).
    static func merged(_ runs: [Run]) -> [Run] {
        var out: [Run] = []
        for run in runs {
            if out.last?.colorId == run.colorId {
                out[out.count - 1].units += run.units
            } else {
                out.append(run)
            }
        }
        return out
    }

    /// One gradient texture per color, built once and reused: a run's
    /// fill runs light at the top to saturated at the bottom (the file's
    /// "subtle gradients"), and re-creating a texture per run per pour
    /// tick would churn allocations mid-animation. Same for the sheen.
    private static var gradientTextures: [Int: SKTexture] = [:]
    private static let sheenTexture: SKTexture = NodeTextures.verticalGradient(
        top: UIColor(white: 1, alpha: 0.08), bottom: UIColor(white: 1, alpha: 0))

    /// Cylindrical shading overlay shared by every liquid column.
    // Strengthened (r2 review): the old 0.12 white core over a
    // 32pt column vanished at thumbnail scale and bands read flat.
    // Deeper edge falloff + a brighter core survive downscaling.
    private static let cylinderTexture: SKTexture = NodeTextures.horizontalGradient(stops: [
        (UIColor(white: 0, alpha: 0.34), 0),
        (UIColor(white: 0, alpha: 0.04), 0.20),
        (UIColor(white: 1, alpha: 0.22), 0.40),
        (UIColor(white: 1, alpha: 0.03), 0.62),
        (UIColor(white: 0, alpha: 0.36), 1),
    ])

    private static func gradientTexture(for color: GameColor, id: Int) -> SKTexture {
        if let tex = gradientTextures[id] { return tex }
        let tex = NodeTextures.verticalGradient(
            top: color.skColor.lightened(0.14), bottom: color.skColor.darkened(0.13))
        gradientTextures[id] = tex
        return tex
    }

    /// Glass/liquid inset as a fraction of the bottle width (Claude #1):
    /// the old ±13pt constants made the liquid 42% of a 45pt bottle.
    /// At 14% the interior stays ~72% of the bottle at every scale
    /// (level 50: 32.4pt wide instead of 19pt), floored at 4pt so the
    /// glass edge never vanishes on the smallest bottles.
    static func inset(for tubeW: CGFloat) -> CGFloat { max(4, tubeW * 0.14) }

    /// Liquid geometry, shared with BottleNode: the chamber starts one
    /// inset above the bottle base and one unit is `segH` tall. `originY` is
    /// the surface height — children are built relative to it, so the
    /// layer can pivot on the surface when the bottle tilts (the surface
    /// stays ~horizontal in world coordinates; see BottleNode.setTilt).
    static func build(runs: [Run], tubeW: CGFloat, segH: CGFloat,
                      palette: [GameColor], mode: ColorAssistanceMode,
                      originY: CGFloat) -> SKNode {
        let node = SKNode()
        let inset = Self.inset(for: tubeW)
        let x = -tubeW / 2 + inset
        let w = tubeW - 2 * inset
        let totalUnits = runs.reduce(0) { $0 + $1.units }
        let totalHeight = totalUnits * segH
        var y: CGFloat = inset
        for run in runs {
            let h = run.units * segH
            guard h > 0.01 else { continue }
            let color = palette[run.colorId % palette.count]
            // A run is one gradient sprite, light at the top fading to
            // the saturated color — never a flat chip, never a seam.
            let sprite = SKSpriteNode(
                texture: gradientTexture(for: color, id: run.colorId),
                size: CGSize(width: w, height: h))
            sprite.position = CGPoint(x: 0, y: y - originY + h / 2)
            node.addChild(sprite)
            if mode.showsOutlines {
                let outline = SKShapeNode(rect: CGRect(x: x, y: y - originY, width: w, height: h))
                outline.fillColor = .clear
                outline.strokeColor = UIColor(white: 0, alpha: 0.4)
                outline.lineWidth = 1.5
                node.addChild(outline)
            }
            y += h
        }
        guard totalHeight > 0.01, let top = runs.last else { return node }
        // Sheen: one soft vertical gradient over the whole liquid, so no
        // seams — bright at the top, fading down. Added before the
        // meniscus and symbols so they stay crisp.
        let sheen = SKSpriteNode(
            texture: sheenTexture,
            size: CGSize(width: w, height: totalHeight))
        sheen.position = CGPoint(x: 0, y: -totalHeight / 2)
        node.addChild(sheen)
        let cylinder = SKSpriteNode(
            texture: cylinderTexture,
            size: CGSize(width: w, height: totalHeight))
        cylinder.position = CGPoint(x: 0, y: -totalHeight / 2)
        node.addChild(cylinder)
        // Curved highlighted meniscus on the top surface only: a bright
        // light-color cap flush with the surface, plus a thin white gloss
        // cap. The old 15pt ellipse bulged above the surface and read as
        // a bubble; this sits on the surface instead. The ellipse height
        // is a fraction of the liquid width (Claude #1): a fixed 8pt
        // height on a 19pt-wide level-50 column was a bulge.
        let topColor = palette[top.colorId % palette.count]
        let meniscusH = max(3, (w - 6) * 0.22)
        let surface = SKShapeNode(ellipseOf: CGSize(width: w - 6, height: meniscusH))
        surface.position = CGPoint(x: 0, y: -meniscusH / 2)
        surface.fillColor = topColor.lightSK
        surface.strokeColor = .clear
        surface.alpha = 0.55
        node.addChild(surface)
        let glossH = max(2, meniscusH * 0.375)
        let gloss = SKShapeNode(ellipseOf: CGSize(width: (w - 6) * 0.7, height: glossH))
        gloss.position = CGPoint(x: 0, y: -glossH / 2)
        gloss.fillColor = UIColor(white: 1, alpha: 0.4)
        gloss.strokeColor = .clear
        node.addChild(gloss)
        // Color Assistance: one SMALL glyph per color run, centered in
        // the run — never the old large white symbols in capsules.
        if mode.showsSymbols {
            var runY: CGFloat = inset
            for run in runs {
                let h = run.units * segH
                if h > 0.01 {
                    addSymbol(for: run.colorId, color: palette[run.colorId % palette.count],
                              centerY: runY + h / 2 - originY, tubeW: tubeW, segH: segH, to: node)
                }
                runY += h
            }
        }
        return node
    }

    private static func addSymbol(for colorId: Int, color: GameColor, centerY: CGFloat,
                                  tubeW: CGFloat, segH: CGFloat, to node: SKNode) {
        let symbol = ColorCatalog.symbol(for: colorId)
        // Floored at ~11pt (Claude #2): at level 50 the proportional
        // size was 6.5pt — not a usable accessibility affordance.
        // The floor fits: the smallest unit is 29.2pt tall and the
        // liquid 32.4pt wide, so an 11pt glyph never overflows its run.
        let size = max(11, min(segH * 0.34, (tubeW - 2 * Self.inset(for: tubeW)) * 0.34))
        let rect = CGRect(x: -size / 2, y: centerY - size / 2, width: size, height: size)
        if symbol == .crescent {
            let moon = SKShapeNode(path: symbol.path(in: rect))
            moon.fillColor = .white
            moon.alpha = 0.85
            moon.strokeColor = .clear
            node.addChild(moon)
            let bite = SKShapeNode(circleOfRadius: size * 0.42)
            bite.position = CGPoint(x: size * 0.22, y: centerY + size * 0.08)
            bite.fillColor = color.skColor
            bite.strokeColor = .clear
            node.addChild(bite)
        } else {
            let sym = SKShapeNode(path: symbol.path(in: rect))
            sym.fillColor = .white
            sym.alpha = 0.85
            sym.strokeColor = .clear
            node.addChild(sym)
        }
    }
}

// MARK: - Bottle node

/// One apothecary bottle (replaces TubeNode): layered glass — contact
/// shadow lives on the shelf (see BoardScene.buildShelves, so it stays
/// put when the bottle lifts), glass back, liquid clipped to the true
/// interior shape (SKCropNode), continuous colored fills with a subtle
/// gradient sheen, curved highlighted meniscus, glass front with edge
/// highlights, visible open neck with an elliptical mouth, and a cork
/// ONLY when complete. Origin is at the bottom-center of the bottle.
final class BottleNode: SKNode {
    let index: Int
    let tubeW: CGFloat
    let segH: CGFloat

    var tubeH: CGFloat { segH * CGFloat(tubeCapacity) + 30 }

    /// The bottle's current tilt, so re-renders during a pour keep the
    /// liquid counter-rotated (see setTilt).
    private var currentTilt: CGFloat = 0

    private var liquidLayer: SKNode!
    private var glassNode: SKShapeNode!
    private var crop: SKCropNode!
    private var glowNode: SKSpriteNode!
    private var hintGlowNode: SKSpriteNode!
    private var corkNode: SKNode?
    private var glassStreaks: [(node: SKShapeNode, alpha: CGFloat)] = []
    private var labelNode: SKNode?
    private var home: CGPoint = .zero

    private var neckW: CGFloat { tubeW * 0.52 }
    private var neckBaseY: CGFloat { tubeH - 16 }
    private var neckTopY: CGFloat { tubeH - 3 }
    /// Where the round shoulder starts curving in from the straight
    /// body wall (mock's apothecary bottle, not a test tube): the
    /// curve spans the top ~0.34 bottle-widths below the neck base.
    private var shoulderY: CGFloat { neckBaseY - tubeW * 0.34 }

    init(index: Int, tubeW: CGFloat, segH: CGFloat) {
        self.index = index
        self.tubeW = tubeW
        self.segH = segH
        super.init()
        buildGlass()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    var homePosition: CGPoint {
        get { home }
        set { home = newValue; position = newValue }
    }

    private func buildGlass() {
        let w = tubeW
        let h = tubeH
        let r = w * 0.28

        // Selection glow, hidden by default.
        glowNode = SKSpriteNode(texture: NodeTextures.glow, color: .white,
                                size: CGSize(width: w * 2.4, height: h * 1.2))
        glowNode.colorBlendFactor = 1
        glowNode.alpha = 0
        glowNode.position = CGPoint(x: 0, y: h / 2)
        glowNode.zPosition = -1
        addChild(glowNode)

        // Hint glow (amber), hidden by default. Separate from the selection
        // glow so a hinted bottle and a selected bottle never fight over one node.
        hintGlowNode = SKSpriteNode(texture: NodeTextures.glow, color: UIColor(hex: 0xFFD60A),
                                    size: CGSize(width: w * 2.2, height: h * 1.1))
        hintGlowNode.colorBlendFactor = 1
        hintGlowNode.alpha = 0
        hintGlowNode.position = CGPoint(x: 0, y: h / 2)
        hintGlowNode.zPosition = -1
        addChild(hintGlowNode)

        // Glass back: body with rounded bottom corners, ROUND
        // shoulders curving into a narrower open neck (the mock's
        // apothecary bottle). The old straight horizontal shoulder
        // line read as a test tube with a box on top; quadratic
        // curves with the control point at the old corner give the
        // shoulder its dome. One path, one silhouette.
        let glassPath = CGMutablePath()
        glassPath.move(to: CGPoint(x: -w / 2 + r, y: 0))
        glassPath.addLine(to: CGPoint(x: w / 2 - r, y: 0))
        glassPath.addArc(center: CGPoint(x: w / 2 - r, y: r), radius: r,
                         startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        glassPath.addLine(to: CGPoint(x: w / 2, y: shoulderY))
        glassPath.addQuadCurve(
            to: CGPoint(x: neckW / 2, y: neckBaseY),
            control: CGPoint(x: w / 2, y: neckBaseY - w * 0.04))
        glassPath.addLine(to: CGPoint(x: neckW / 2, y: neckTopY))
        glassPath.addLine(to: CGPoint(x: -neckW / 2, y: neckTopY))
        glassPath.addLine(to: CGPoint(x: -neckW / 2, y: neckBaseY))
        glassPath.addQuadCurve(
            to: CGPoint(x: -w / 2, y: shoulderY),
            control: CGPoint(x: -w / 2, y: neckBaseY - w * 0.04))
        glassPath.addLine(to: CGPoint(x: -w / 2, y: r))
        glassPath.addArc(center: CGPoint(x: -w / 2 + r, y: r), radius: r,
                         startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
        glassPath.closeSubpath()
        let glass = SKShapeNode(path: glassPath)
        glass.fillColor = UIColor(hex: CabinetTheme.honeyOak.glassTint)
            .withAlphaComponent(0.10)
        // Softened outline (r2 review): alpha 0.92 at 3pt on a 45pt
        // bottle was a sticker keyline, the highest-contrast edge in
        // the frame. Weight now lives in the base band and rim.
        glass.strokeColor = UIColor(white: 1, alpha: 0.45)
        glass.lineWidth = 1.75
        glass.zPosition = SceneZ.bottleGlass
        addChild(glass)
        glassNode = glass

        // Thick glass base band: weight at the bottom of the vessel
        // (ChatGPT download review: thin outline = test tube; a
        // weighted base + rim reads as apothecary glass).
        let baseBand = SKShapeNode(
            rect: CGRect(x: -w / 2 + 3, y: 2, width: w - 6, height: 7),
            cornerRadius: 3.5)
        baseBand.fillColor = UIColor(white: 1, alpha: 0.16)
        baseBand.strokeColor = UIColor(white: 1, alpha: 0.35)
        baseBand.lineWidth = 1
        baseBand.zPosition = SceneZ.bottleBaseBand
        addChild(baseBand)

        // Open neck: a dark elliptical mouth at the top of the neck, with
        // a light rim. The cork (setCorked) covers it when complete.
        let mouth = SKShapeNode(ellipseOf: CGSize(width: neckW, height: 7))
        mouth.position = CGPoint(x: 0, y: neckTopY)
        mouth.fillColor = UIColor(hex: 0x1E130C).withAlphaComponent(0.9)
        mouth.strokeColor = UIColor(white: 1, alpha: 0.45)
        mouth.lineWidth = 1.5
        mouth.zPosition = SceneZ.bottleMouth
        addChild(mouth)

        // Glass front: specular streaks down the left side. Positions
        // and widths are fractions of tubeW (Claude #3): at tubeW 45
        // the old absolute offsets put the glint dead center on the
        // liquid and the right streak inside the liquid's right edge.
        let stripe = SKShapeNode(rect: CGRect(x: -w / 2 + w * 0.15, y: 16,
                                              width: max(3, w * 0.09),
                                              height: max(20, shoulderY - 22)),
                                 cornerRadius: 3)
        stripe.fillColor = UIColor(white: 1, alpha: 0.18)
        stripe.strokeColor = .clear
        stripe.zPosition = SceneZ.bottleBaseBand
        addChild(stripe)
        glassStreaks.append((stripe, stripe.alpha))
        let glint = SKShapeNode(rect: CGRect(x: -w / 2 + w * 0.30,
                                             y: shoulderY - 48,
                                             width: max(2, w * 0.045), height: 40),
                                cornerRadius: 1.5)
        glint.fillColor = UIColor(white: 1, alpha: 0.32)
        glint.strokeColor = .clear
        glint.zPosition = SceneZ.bottleBaseBand
        addChild(glint)
        glassStreaks.append((glint, glint.alpha))
        // Fainter streak down the right side, so the glass reads as a
        // rounded volume rather than a flat pane.
        let rightStreak = SKShapeNode(rect: CGRect(x: w / 2 - w * 0.21, y: 24,
                                                   width: max(1.5, w * 0.03),
                                                   height: max(20, shoulderY - 34)),
                                      cornerRadius: 1)
        rightStreak.fillColor = UIColor(white: 1, alpha: 0.14)
        rightStreak.strokeColor = .clear
        rightStreak.zPosition = SceneZ.bottleBaseBand
        addChild(rightStreak)
        glassStreaks.append((rightStreak, rightStreak.alpha))

        // Liquids, clipped to the true interior shape: the body interior
        // (rounded) plus the neck interior above it. The mask insets
        // with the same proportional inset as the liquid (Claude #1).
        crop = SKCropNode()
        let inset = LiquidRenderer.inset(for: w)
        // Interior mask mirrors the glass: rounded base, straight
        // walls, round shoulders curving into the neck — so liquid
        // never pokes through the shoulder dome at full fill.
        let iw = w - 2 * inset
        let maskPath = CGMutablePath()
        let mr = iw * 0.22
        maskPath.move(to: CGPoint(x: -iw / 2 + mr, y: inset))
        maskPath.addLine(to: CGPoint(x: iw / 2 - mr, y: inset))
        maskPath.addArc(center: CGPoint(x: iw / 2 - mr, y: inset + mr),
                        radius: mr, startAngle: -.pi / 2, endAngle: 0,
                        clockwise: false)
        maskPath.addLine(to: CGPoint(x: iw / 2, y: shoulderY))
        maskPath.addQuadCurve(
            to: CGPoint(x: neckW / 2 - 4, y: neckBaseY),
            control: CGPoint(x: iw / 2, y: neckBaseY - w * 0.04))
        maskPath.addLine(to: CGPoint(x: neckW / 2 - 4, y: neckTopY))
        maskPath.addLine(to: CGPoint(x: -neckW / 2 + 4, y: neckTopY))
        maskPath.addLine(to: CGPoint(x: -neckW / 2 + 4, y: neckBaseY))
        maskPath.addQuadCurve(
            to: CGPoint(x: -iw / 2, y: shoulderY),
            control: CGPoint(x: -iw / 2, y: neckBaseY - w * 0.04))
        maskPath.addLine(to: CGPoint(x: -iw / 2, y: inset + mr))
        maskPath.addArc(center: CGPoint(x: -iw / 2 + mr, y: inset + mr),
                        radius: mr, startAngle: .pi, endAngle: 3 * .pi / 2,
                        clockwise: false)
        maskPath.closeSubpath()
        let mask = SKShapeNode(path: maskPath)
        mask.fillColor = .white
        mask.strokeColor = .clear
        crop.maskNode = mask
        crop.zPosition = SceneZ.bottleLiquid
        liquidLayer = SKNode()
        crop.addChild(liquidLayer)
        addChild(crop)
    }

    /// Rebuild the liquid from model state (discrete units).
    func render(_ tube: TubeState, palette: [GameColor]) {
        renderRuns(LiquidRenderer.runs(for: tube), palette: palette)
    }

    /// Rebuild the liquid from explicit runs (fractional during a pour).
    /// The layer pivots on the current surface, so a tilted bottle keeps
    /// its surface ~horizontal; the rotation itself is left alone here —
    /// setTilt owns it — so per-tick re-renders during a transfer never
    /// fight the tilt animation.
    func renderRuns(_ runs: [LiquidRenderer.Run], palette: [GameColor]) {
        let merged = LiquidRenderer.merged(runs)
        let totalUnits = merged.reduce(0) { $0 + $1.units }
        // Empty bottles read as EMPTY glass. r6 review: fill alpha
        // 0.13 > filled 0.10 was physically backwards and read
        // smoky grey-brown (recess hue dominates a tint fill).
        // Empty fill now sits BELOW filled (0.05) and the vessel
        // is carried by edge/specular definition instead: brighter
        // outline + full-strength streaks.
        let empty = totalUnits <= 0.01
        glassNode.fillColor = UIColor(hex: CabinetTheme.honeyOak.glassTint)
            .withAlphaComponent(empty ? 0.05 : 0.10)
        glassNode.strokeColor = UIColor(white: 1, alpha: empty ? 0.80 : 0.45)
        glassNode.lineWidth = empty ? 2.25 : 1.75
        for streak in glassStreaks {
            streak.node.alpha = empty ? 1 : 0.8
        }
        let surfaceY = LiquidRenderer.inset(for: tubeW) + totalUnits * segH
        liquidLayer.removeAllChildren()
        liquidLayer.position = CGPoint(x: 0, y: surfaceY)
        let mode = DisplaySettings.shared.colorAssistance
        liquidLayer.addChild(LiquidRenderer.build(
            runs: merged, tubeW: tubeW, segH: segH,
            palette: palette, mode: mode, originY: surfaceY))
    }

    /// Tilt the bottle toward the destination and counter-rotate the
    /// liquid layer by the same angle, so the surface stays ~horizontal
    /// in world coordinates (analytical approximation, no fluid sim).
    /// The layer pivots on the surface (see renderRuns), so the surface
    /// keeps its world height while the glass tilts around it.
    func setTilt(_ angle: CGFloat, duration: TimeInterval) {
        currentTilt = angle
        removeAction(forKey: "tilt")
        liquidLayer.removeAction(forKey: "countertilt")
        let tilt = SKAction.rotate(toAngle: angle, duration: duration)
        tilt.timingMode = .easeInEaseOut
        run(tilt, withKey: "tilt")
        let counter = SKAction.rotate(toAngle: -angle, duration: duration)
        counter.timingMode = .easeInEaseOut
        liquidLayer.run(counter, withKey: "countertilt")
    }

    func untilt(duration: TimeInterval = 0.18) {
        setTilt(0, duration: duration)
    }

    /// The cork: visual only, shown only when the bottle is complete.
    /// Animated (pop-in) from animateComplete; instant everywhere else
    /// (renderAll re-asserts the state after undo/shuffle/restart).
    /// Undo still works — the cork never locks a bottle.
    func setCorked(_ corked: Bool, animate: Bool) {
        guard corked else {
            corkNode?.removeFromParent()
            corkNode = nil
            labelNode?.removeFromParent()
            labelNode = nil
            return
        }
        setCompletionLabel(animate: animate)
        guard corkNode == nil else { return }
        let node = SKNode()
        node.position = CGPoint(x: 0, y: neckTopY + 4)
        let body = SKShapeNode(rect: CGRect(x: -neckW / 2 + 1, y: -6,
                                            width: neckW - 2, height: 13),
                               cornerRadius: 4)
        body.fillColor = UIColor(hex: 0xC89B6A)
        body.strokeColor = UIColor(hex: 0x8A6A42)
        body.lineWidth = 1
        node.addChild(body)
        for dy in [-2.0, 2.0] {
            let groove = SKShapeNode(rect: CGRect(x: -neckW / 2 + 3, y: dy,
                                                  width: neckW - 6, height: 1))
            groove.fillColor = UIColor.black.withAlphaComponent(0.18)
            groove.strokeColor = .clear
            node.addChild(groove)
        }
        let top = SKShapeNode(ellipseOf: CGSize(width: neckW - 2, height: 5))
        top.position = CGPoint(x: 0, y: 7)
        top.fillColor = UIColor(hex: 0xD9B380)
        top.strokeColor = .clear
        node.addChild(top)
        node.zPosition = SceneZ.bottleCork
        addChild(node)
        corkNode = node
        if animate {
            node.setScale(0.01)
            node.run(.sequence([
                .scale(to: 1.12, duration: 0.12),
                .scale(to: 1.0, duration: 0.12),
            ]))
        }
    }

    /// The completion label: a small parchment tag with a brass check,
    /// tied on the bottle front when it is finished — the permanent
    /// "done" read alongside the cork, so a completed bottle is
    /// identifiable at a glance in a dense 13-bottle board, not only
    /// during the completion sparkle. Visual only; Undo removes it
    /// with the cork (renderAll re-asserts both from the model).
    private func setCompletionLabel(animate: Bool) {
        guard labelNode == nil else { return }
        let w = tubeW
        let tagW = max(18, w * 0.44)
        let tagH = max(12, w * 0.30)
        let node = SKNode()
        // Hung OUTSIDE the silhouette at neck height, clear of
        // shoulder and liquid (r4 reviews: at x 0.30w / neckBaseY-8
        // the tag still crossed the shoulder and upper liquid).
        // Left edge sits beyond the neck wall; bottom edge above
        // a full liquid surface; the string ties it to the neck.
        node.position = CGPoint(x: w * 0.54, y: neckBaseY + 6)
        node.zRotation = 0.10
        let string = SKShapeNode(path: {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -tagW / 2 + 4, y: 2))
            path.addLine(to: CGPoint(x: -w * 0.30, y: 8))
            return path
        }())
        string.strokeColor = UIColor(hex: CabinetTheme.honeyOak.brassDark)
        string.lineWidth = 1.2
        string.fillColor = .clear
        node.addChild(string)
        let tag = SKShapeNode(
            rect: CGRect(x: -tagW / 2, y: -tagH / 2, width: tagW, height: tagH),
            cornerRadius: 4)
        tag.fillColor = UIColor(hex: CabinetTheme.honeyOak.parchment)
        tag.strokeColor = UIColor(hex: CabinetTheme.honeyOak.brassDark)
        tag.lineWidth = 1.2
        node.addChild(tag)
        // Brass check, drawn as two strokes (no font dependency).
        let check = CGMutablePath()
        check.move(to: CGPoint(x: -tagW * 0.22, y: 0))
        check.addLine(to: CGPoint(x: -tagW * 0.05, y: -tagH * 0.22))
        check.addLine(to: CGPoint(x: tagW * 0.24, y: tagH * 0.24))
        let checkNode = SKShapeNode(path: check)
        checkNode.strokeColor = UIColor(hex: CabinetTheme.honeyOak.brassDark)
        checkNode.lineWidth = max(2, w * 0.05)
        checkNode.lineCap = .round
        checkNode.lineJoin = .round
        checkNode.fillColor = .clear
        node.addChild(checkNode)
        // String hole dot at the tag's left edge.
        let hole = SKShapeNode(circleOfRadius: max(1.6, w * 0.035))
        hole.position = CGPoint(x: -tagW / 2 + 4, y: 0)
        hole.fillColor = UIColor(hex: CabinetTheme.honeyOak.deepWood)
        hole.strokeColor = .clear
        node.addChild(hole)
        node.zPosition = SceneZ.bottleTag
        addChild(node)
        labelNode = node
        if animate {
            node.setScale(0.01)
            node.run(.sequence([
                .wait(forDuration: 0.1),
                .scale(to: 1.1, duration: 0.12),
                .scale(to: 1.0, duration: 0.12),
            ]))
        }
    }

    func setSelected(_ selected: Bool) {
        removeAction(forKey: "lift")
        let lift = SKAction.moveTo(y: home.y + (selected ? 16 : 0), duration: 0.18)
        lift.timingMode = .easeInEaseOut
        run(lift, withKey: "lift")
        glowNode.removeAction(forKey: "glowfade")
        glowNode.run(.fadeAlpha(to: selected ? 0.45 : 0, duration: 0.2), withKey: "glowfade")
    }

    /// Amber glow marking a bottle the Hint booster points at (source or
    /// destination). Cleared when the hint is used, dismissed, or acted on.
    func setHinted(_ hinted: Bool) {
        hintGlowNode.removeAction(forKey: "hintfade")
        hintGlowNode.run(.fadeAlpha(to: hinted ? 0.55 : 0, duration: 0.2), withKey: "hintfade")
    }

    /// Gentle settle pop when new liquid lands (small — the old 1.08 pop
    /// read as a bounce; the pour's own motion carries the juice now).
    func popTop() {
        liquidLayer.removeAction(forKey: "pop")
        liquidLayer.setScale(1.0)
        let pop = SKAction.sequence([
            .scale(to: 1.04, duration: 0.10),
            .scale(to: 1.0, duration: 0.16),
        ])
        pop.timingMode = .easeInEaseOut
        liquidLayer.run(pop, withKey: "pop")
    }

    /// Wiggle for an illegal move. Net displacement is zero.
    func shake() {
        removeAction(forKey: "shake")
        let shake = SKAction.sequence([
            .moveBy(x: -10, y: 0, duration: 0.05),
            .moveBy(x: 20, y: 0, duration: 0.08),
            .moveBy(x: -14, y: 0, duration: 0.06),
            .moveBy(x: 4, y: 0, duration: 0.05),
        ])
        run(shake, withKey: "shake")
    }
}

// MARK: - Colorblind symbols (MATCH 20)

extension ColorSymbol {
    /// Vector path for the symbol, in the node's own (y-up) coordinates,
    /// centered on `rect`. Every color maps to a different shape, so the
    /// board reads without color alone. The crescent returns its outer
    /// circle; the caller cuts the bite with a liquid-colored occluder.
    func path(in rect: CGRect) -> CGPath {
        let cx = rect.midX, cy = rect.midY
        let r = min(rect.width, rect.height) / 2
        let path = CGMutablePath()
        func poly(_ pts: [(CGFloat, CGFloat)]) {
            for (i, p) in pts.enumerated() {
                let pt = CGPoint(x: cx + p.0 * r, y: cy + p.1 * r)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
        }
        switch self {
        case .circle:
            path.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        case .triangle:
            poly([(0, 1), (-0.95, -0.75), (0.95, -0.75)])
        case .square:
            poly([(-0.85, 0.85), (0.85, 0.85), (0.85, -0.85), (-0.85, -0.85)])
        case .diamond:
            poly([(0, 1), (0.85, 0), (0, -1), (-0.85, 0)])
        case .star:
            for i in 0..<10 {
                let a = CGFloat(i) * .pi / 5 + .pi / 2
                let rr = i % 2 == 0 ? r : r * 0.45
                let pt = CGPoint(x: cx + rr * cos(a), y: cy + rr * sin(a))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
        case .heart:
            // Bottom tip at cy - 0.85r, lobes at the top.
            path.move(to: CGPoint(x: cx, y: cy - 0.85 * r))
            path.addCurve(to: CGPoint(x: cx - 0.95 * r, y: cy + 0.15 * r),
                          control1: CGPoint(x: cx - 0.55 * r, y: cy - 0.85 * r),
                          control2: CGPoint(x: cx - 1.0 * r, y: cy - 0.45 * r))
            path.addCurve(to: CGPoint(x: cx, y: cy + 0.75 * r),
                          control1: CGPoint(x: cx - 0.9 * r, y: cy + 0.8 * r),
                          control2: CGPoint(x: cx - 0.45 * r, y: cy + 0.75 * r))
            path.addCurve(to: CGPoint(x: cx + 0.95 * r, y: cy + 0.15 * r),
                          control1: CGPoint(x: cx + 0.45 * r, y: cy + 0.75 * r),
                          control2: CGPoint(x: cx + 0.9 * r, y: cy + 0.8 * r))
            path.addCurve(to: CGPoint(x: cx, y: cy - 0.85 * r),
                          control1: CGPoint(x: cx + 1.0 * r, y: cy - 0.45 * r),
                          control2: CGPoint(x: cx + 0.55 * r, y: cy - 0.85 * r))
            path.closeSubpath()
        case .hexagon:
            poly((0..<6).map { i in
                let a = CGFloat(i) * .pi / 3 + .pi / 6
                return (cos(a), sin(a))
            })
        case .crescent:
            path.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        case .plus:
            // `poly` multiplies by r, so t must be a unit fraction.
            // The old `r * 0.36` double-scaled: the polygon
            // self-intersected and filled as a checkerboard. Plus never
            // renders in-game (max 8 colors), so this only ever showed
            // in the cabinet bottles (run 48286900190, bottle 3).
            let t: CGFloat = 0.36
            poly([(-t, 1), (t, 1), (t, t), (1, t), (1, -t), (t, -t),
                  (t, -1), (-t, -1), (-t, -t), (-1, -t), (-1, t), (-t, t)])
        case .bolt:
            poly([(0.35, 1), (-0.35, 0.05), (0.05, 0.05),
                  (-0.35, -1), (0.45, -0.05), (0.05, -0.05)])
        }
        return path
    }
}
