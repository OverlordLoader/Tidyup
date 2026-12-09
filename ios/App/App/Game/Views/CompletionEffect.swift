import SpriteKit
import UIKit

/// The completion treatment for a finished bottle (ChatGPT liquid
/// direction, Dec 9): liquid settles, the cork pops in, 2-3 gold
/// sparkles, a gentle cork sound, a subtle haptic, and a small permanent
/// indicator — no big explosion. The old animateComplete (30-particle
/// burst + 1.10 scale pop) was too much. The cork is visual only; Undo
/// still works — renderAll re-asserts cork state from the model.
enum CompletionEffect {
    static func play(on node: BottleNode, palette: [GameColor]) {
        node.setCorked(true, animate: true)
        SoundManager.shared.play(.pop)
        Haptics.select()
        let gold = UIColor(hex: 0xE8B34B)
        for i in 0..<3 {
            let sparkle = SKSpriteNode(texture: NodeTextures.softCircle, color: gold,
                                       size: CGSize(width: 10, height: 10))
            sparkle.colorBlendFactor = 1
            sparkle.zPosition = 30
            let dx: CGFloat = [-16, 0, 16][i]
            sparkle.position = CGPoint(x: dx, y: node.tubeH - 6)
            node.addChild(sparkle)
            let rise = SKAction.sequence([
                .group([
                    .moveBy(x: dx * 0.3, y: 20, duration: 0.35),
                    .fadeAlpha(to: 0, duration: 0.35),
                    .scale(to: 0.4, duration: 0.35),
                ]),
                .removeFromParent(),
            ])
            sparkle.run(rise)
        }
    }
}
