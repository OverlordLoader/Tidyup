import SpriteKit
import UIKit

/// The pour animation for one transfer (ChatGPT liquid direction, Dec 9).
///
/// Phases, total ~0.6-1.0s (each scaled by
/// DisplaySettings.shared.animationScale when fast animations are on):
/// lift 100-150ms, move+tilt 140-220ms, continuous transfer 220-450ms,
/// return 140-200ms, settle 120-180ms. The stream is a continuous curved
/// shape from the source mouth to the target mouth on a foreground layer,
/// and the liquid volume changes continuously in BOTH bottles during the
/// transfer (fractional runs — see BottleNode.renderRuns). The liquid
/// surface stays ~horizontal while tilted (BottleNode.setTilt
/// counter-rotates the liquid layer about the surface; analytical
/// approximation, no fluid sim).
///
/// What already existed (BoardScene.animatePour, pre-rebuild): the source
/// drained instantly, the source tilted a shallow 0.4 rad, three blobs
/// flew along a curve, and the destination filled at +0.66s with a
/// 14-particle burst. This replaces the blobs with a real stream and the
/// stepped fill with a continuous one; the event-queue serialization,
/// commit-once model commit, and rebuild-on-resize safety net are
/// unchanged — the engine still commits the move before this runs, and
/// the scene's visualTubes shadow is what animates here.
final class PourAnimator {
    private weak var scene: SKScene?
    private var streamNode: SKShapeNode?
    private var glossNode: SKShapeNode?

    init(scene: SKScene) {
        self.scene = scene
    }

    /// Runs the pour. `sourceBefore`/`targetBefore` are the visual states
    /// before the move; `sourceAfter`/`targetAfter` are the visual states
    /// after it (the scene computes both from its visualTubes shadow).
    /// Completion fires after the bottle is back home and settled.
    func run(move: PourMove, from: BottleNode, to: BottleNode,
             sourceBefore: TubeState, targetBefore: TubeState,
             sourceAfter: TubeState, targetAfter: TubeState,
             palette: [GameColor], completion: @escaping () -> Void) {
        guard let scene else { completion(); return }
        let scale = Double(DisplaySettings.shared.animationScale)
        let liftDur = 0.12 * scale
        let moveDur = 0.18 * scale
        let transferDur = min(0.45, 0.28 + 0.06 * Double(max(move.count - 1, 0))) * scale
        let returnDur = 0.17 * scale
        let settleDur = 0.12 * scale
        let dir: CGFloat = to.position.x > from.position.x ? -1 : 1
        let home = from.homePosition
        let pourX = (from.position.x + to.position.x) / 2
        // Hover above the HIGHER of the two homes (Claude #18): a
        // bottom-row -> top-row pour used the source's home only and
        // hovered ~147pt below the destination mouth, pouring upward.
        let pourY = max(home.y, to.homePosition.y) + 64
        let color = palette[move.color % palette.count].skColor

        // The pour consumes the selection: drop the glow, cancel the lift
        // action, and let this sequence own the bottle's position from here.
        from.setSelected(false)
        from.removeAction(forKey: "lift")

        let sequence = SKAction.sequence([
            // Lift: rise slightly and start tilting toward the target.
            // The source rides above its neighbours (Claude #16): all
            // bottles sit at zPosition 0, so a lower-index source was
            // drawn beneath every bottle it travelled over.
            .run { [weak from] in
                guard let from else { return }
                from.zPosition = 15
                from.setTilt(0.35 * dir, duration: liftDur)
                from.run(.moveTo(y: home.y + 14, duration: liftDur), withKey: "pourlift")
            },
            .wait(forDuration: liftDur),
            // Move + tilt: hover between the bottles, mouth toward the target.
            .run { [weak from] in
                guard let from else { return }
                from.setTilt(0.85 * dir, duration: moveDur)
                from.run(.move(to: CGPoint(x: pourX, y: pourY), duration: moveDur),
                         withKey: "pourmove")
            },
            .wait(forDuration: moveDur),
            // Transfer: continuous stream, both volumes moving together.
            // NOTE (stream fix, Dec 10): these blocks MUST capture self
            // strongly. BoardScene.animatePour creates this animator as a
            // local and nothing else retains it; the scene retains the
            // sequence, the sequence retains its blocks, and the blocks
            // are the animator's only lifeline. The old `[weak self]`
            // captures let the animator deallocate the moment animatePour
            // returned — before the first frame — so beginStream,
            // renderTransfer, updateStream, and the pour sound silently
            // never ran, while tilt/move/return still worked because they
            // go through `from` (owned by the scene). There is no retain
            // cycle: scene -> sequence -> blocks -> animator, and the
            // animator's scene reference is weak; when the sequence
            // finishes, the scene releases it and the animator goes away.
            .run {
                SoundManager.shared.play(.pour)
                self.beginStream(color: color)
            },
            .customAction(withDuration: transferDur) { [weak from, weak to] _, elapsed in
                guard let from, let to else { return }
                let p = min(1, max(0, elapsed / CGFloat(transferDur)))
                self.renderTransfer(progress: p, move: move,
                                    from: from, to: to,
                                    sourceBefore: sourceBefore, targetBefore: targetBefore,
                                    palette: palette)
                self.updateStream(from: from, to: to, color: color)
            },
            .run { [weak from, weak to] in
                self.endStream()
                guard let from, let to else { return }
                from.render(sourceAfter, palette: palette)
                to.render(targetAfter, palette: palette)
                to.popTop()
                SoundManager.shared.play(.pop)
                Haptics.pour()
            },
            // Return: back home, untilt, back to the shared z-plane.
            .run { [weak from] in
                guard let from else { return }
                from.removeAction(forKey: "pourlift")
                from.removeAction(forKey: "pourmove")
                from.zPosition = 0
                from.untilt(duration: returnDur)
                from.run(.move(to: home, duration: returnDur), withKey: "pourreturn")
            },
            .wait(forDuration: returnDur),
            // Settle: a breath before the next event.
            .wait(forDuration: settleDur),
        ])
        scene.run(sequence, completion: completion)
    }

    // MARK: - Fractional transfer rendering

    private func renderTransfer(progress p: CGFloat, move: PourMove,
                                from: BottleNode, to: BottleNode,
                                sourceBefore: TubeState, targetBefore: TubeState,
                                palette: [GameColor]) {
        // Source: what is left, plus the not-yet-poured remainder of the
        // moving run on top. Target: what was there, plus the poured part
        // of the moving run on top. Adjacent same-color runs merge, so a
        // partial top run never shows a seam.
        var sourceRuns = LiquidRenderer.runs(
            for: TubeState(segments: Array(sourceBefore.segments.dropLast(move.count))))
        sourceRuns.append(LiquidRenderer.Run(colorId: move.color,
                                             units: CGFloat(move.count) * (1 - p)))
        var targetRuns = LiquidRenderer.runs(for: targetBefore)
        targetRuns.append(LiquidRenderer.Run(colorId: move.color,
                                             units: CGFloat(move.count) * p))
        from.renderRuns(sourceRuns, palette: palette)
        to.renderRuns(targetRuns, palette: palette)
    }

    // MARK: - Stream

    private func beginStream(color: SKColor) {
        guard let scene else { return }
        let stream = SKShapeNode()
        stream.strokeColor = color
        stream.lineWidth = 9
        stream.lineCap = .round
        stream.zPosition = 20
        scene.addChild(stream)
        streamNode = stream
        let gloss = SKShapeNode()
        gloss.strokeColor = UIColor(white: 1, alpha: 0.5)
        gloss.lineWidth = 3
        gloss.lineCap = .round
        gloss.zPosition = 21
        scene.addChild(gloss)
        glossNode = gloss
    }

    private func updateStream(from: BottleNode, to: BottleNode, color: SKColor) {
        guard let scene, let streamNode, let glossNode else { return }
        let start = from.convert(CGPoint(x: 0, y: from.tubeH), to: scene)
        let end = to.convert(CGPoint(x: 0, y: to.tubeH), to: scene)
        // The control point biases toward the target (Claude #17): 40pt
        // above both mouths arced the stream upward like a fountain —
        // the source mouth already sits above the target mouth.
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end,
                          control: CGPoint(x: (start.x + end.x) / 2,
                                           y: min(start.y, end.y) + 20))
        streamNode.path = path
        glossNode.path = path
    }

    private func endStream() {
        streamNode?.removeFromParent()
        glossNode?.removeFromParent()
        streamNode = nil
        glossNode = nil
    }
}
