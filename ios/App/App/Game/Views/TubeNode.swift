import SpriteKit
import UIKit

// MARK: - Procedural textures

/// All textures are generated in code: no image assets needed.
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
}

// MARK: - Tube node

/// One test tube. Origin is at the bottom-center of the tube.
final class TubeNode: SKNode {
    let index: Int
    let tubeW: CGFloat
    let segH: CGFloat

    var tubeH: CGFloat { segH * CGFloat(tubeCapacity) + 30 }

    private var liquidLayer: SKNode!
    private var glowNode: SKSpriteNode!
    private var hintGlowNode: SKSpriteNode!
    private var home: CGPoint = .zero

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

        // Selection glow, hidden by default.
        glowNode = SKSpriteNode(texture: NodeTextures.glow, color: .white,
                                size: CGSize(width: w * 2.4, height: h * 1.2))
        glowNode.colorBlendFactor = 1
        glowNode.alpha = 0
        glowNode.position = CGPoint(x: 0, y: h / 2)
        glowNode.zPosition = -1
        addChild(glowNode)

        // Hint glow (amber), hidden by default. Separate from the selection
        // glow so a hinted tube and a selected tube never fight over one node.
        hintGlowNode = SKSpriteNode(texture: NodeTextures.glow, color: UIColor(hex: 0xFFD60A),
                                    size: CGSize(width: w * 2.2, height: h * 1.1))
        hintGlowNode.colorBlendFactor = 1
        hintGlowNode.alpha = 0
        hintGlowNode.position = CGPoint(x: 0, y: h / 2)
        hintGlowNode.zPosition = -1
        addChild(hintGlowNode)

        // Glass body.
        let glass = SKShapeNode(rect: CGRect(x: -w / 2, y: 0, width: w, height: h),
                                cornerRadius: w * 0.28)
        glass.fillColor = UIColor(white: 1, alpha: 0.08)
        glass.strokeColor = UIColor(white: 1, alpha: 0.55)
        glass.lineWidth = 6
        glass.zPosition = 10
        addChild(glass)

        // Specular stripe on the glass.
        let stripe = SKShapeNode(rect: CGRect(x: -w / 2 + 10, y: 16, width: 8, height: h - 32),
                                 cornerRadius: 4)
        stripe.fillColor = UIColor(white: 1, alpha: 0.20)
        stripe.strokeColor = .clear
        stripe.zPosition = 11
        addChild(stripe)

        // Liquids, clipped to the tube interior.
        let crop = SKCropNode()
        let mask = SKShapeNode(rect: CGRect(x: -w / 2 + 11, y: 11, width: w - 22, height: h - 22),
                               cornerRadius: w * 0.22)
        mask.fillColor = .white
        mask.strokeColor = .clear
        crop.maskNode = mask
        crop.zPosition = 5
        liquidLayer = SKNode()
        crop.addChild(liquidLayer)
        addChild(crop)
    }

    /// Rebuild the liquid segments from model state.
    func render(_ tube: TubeState, palette: [GameColor]) {
        liquidLayer.removeAllChildren()
        let w = tubeW
        for (i, colorId) in tube.segments.enumerated() {
            let color = palette[colorId % palette.count]
            let y = 13 + CGFloat(i) * segH
            let seg = SKShapeNode(rect: CGRect(x: -w / 2 + 13, y: y, width: w - 26, height: segH - 4),
                                  cornerRadius: 8)
            seg.fillColor = color.skColor
            seg.strokeColor = .clear
            liquidLayer.addChild(seg)
            // MATCH 20 — every color carries its own symbol, drawn ON the
            // liquid so the board reads without color alone. White on the
            // liquid, one symbol per segment.
            let symbol = ColorCatalog.symbol(for: colorId)
            let size = min(segH * 0.55, w * 0.5)
            let rect = CGRect(x: -size / 2, y: y + segH / 2 - size / 2,
                              width: size, height: size)
            if symbol == .crescent {
                // A crescent is a circle with a bite taken out of it: white
                // circle, then an occluder in the liquid's own color.
                let moon = SKShapeNode(path: symbol.path(in: rect))
                moon.fillColor = .white
                moon.alpha = 0.9
                moon.strokeColor = .clear
                moon.zPosition = 1
                liquidLayer.addChild(moon)
                let bite = SKShapeNode(circleOfRadius: size * 0.42)
                bite.position = CGPoint(x: size * 0.22, y: y + segH / 2 + size * 0.08)
                bite.fillColor = color.skColor
                bite.strokeColor = .clear
                bite.zPosition = 2
                liquidLayer.addChild(bite)
            } else {
                let sym = SKShapeNode(path: symbol.path(in: rect))
                sym.fillColor = .white
                sym.alpha = 0.9
                sym.strokeColor = .clear
                sym.zPosition = 1
                liquidLayer.addChild(sym)
            }
            if i == tube.segments.count - 1 {
                // Meniscus: a thin bright cap flush with the top of the
                // liquid. The old 15pt ellipse bulged 6pt above the
                // surface and read as a bubble on every tube (see the
                // mid-run captures); this sits on the surface instead.
                let surface = SKShapeNode(ellipseOf: CGSize(width: w - 32, height: 8))
                surface.position = CGPoint(x: 0, y: y + segH - 8)
                surface.fillColor = color.lightSK
                surface.strokeColor = .clear
                surface.alpha = 0.95
                liquidLayer.addChild(surface)
            }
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

    /// Amber glow marking a tube the Hint booster points at (source or
    /// destination). Cleared when the hint is used, dismissed, or acted on.
    func setHinted(_ hinted: Bool) {
        hintGlowNode.removeAction(forKey: "hintfade")
        hintGlowNode.run(.fadeAlpha(to: hinted ? 0.55 : 0, duration: 0.2), withKey: "hintfade")
    }

    /// Juicy pop when new liquid lands.
    func popTop() {
        liquidLayer.removeAction(forKey: "pop")
        liquidLayer.setScale(1.0)
        let pop = SKAction.sequence([
            .scale(to: 1.08, duration: 0.10),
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

    /// Tip toward the destination tube while pouring.
    func tilt(angle: CGFloat) {
        removeAction(forKey: "tilt")
        let a = SKAction.rotate(toAngle: angle, duration: 0.18)
        a.timingMode = .easeInEaseOut
        run(a, withKey: "tilt")
    }

    func untilt() { tilt(angle: 0) }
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
