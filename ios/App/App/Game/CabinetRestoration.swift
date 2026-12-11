import Foundation

/// Cabinet restoration foundation: completing ladder levels restores
/// pieces of the apothecary cabinet, earned by play only — no coins,
/// no purchases, no timers. Progress is derived from ProgressStore's
/// persisted stars/unlocked, so it survives relaunch with no second
/// ledger to drift. The catalog is data: later packages can add
/// pieces (or cabinet skins) without touching the derivation.
struct RestorationPiece: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    /// SF Symbol drawn code-side on the collection screen and the
    /// home cabinet's decor strip. Supplied PNG art stays unwired.
    let icon: String
    /// Distinct ladder levels that must be completed to restore it.
    let requiredLevels: Int
}

enum CabinetRestoration {
    static let pieces: [RestorationPiece] = [
        .init(id: "brass-knobs", name: "Brass Knobs",
              detail: "Polished knobs for the cabinet doors.",
              icon: "circle.fill", requiredLevels: 1),
        .init(id: "herb-bundle", name: "Herb Bundle",
              detail: "Dried herbs hang beside the shelves again.",
              icon: "leaf.fill", requiredLevels: 3),
        .init(id: "lantern", name: "Lantern",
              detail: "The corner lanterns are lit again.",
              icon: "lightbulb.fill", requiredLevels: 5),
        .init(id: "shelf-trim", name: "Shelf Trim",
              detail: "Honey-oak trim along every plank edge.",
              icon: "rectangle.fill", requiredLevels: 10),
        .init(id: "cork-rack", name: "Cork Rack",
              detail: "A rack of spare corks by the bottles.",
              icon: "square.grid.3x3.fill", requiredLevels: 15),
        .init(id: "garland", name: "Garland",
              detail: "A leafy garland across the cabinet top.",
              icon: "laurel.leading", requiredLevels: 25),
        .init(id: "glass-doors", name: "Glass Doors",
              detail: "Clear panes replace the scuffed door panels.",
              icon: "rectangle.split.2x1.fill", requiredLevels: 40),
        .init(id: "brass-plaque", name: "Brass Plaque",
              detail: "The engraved plaque is polished bright.",
              icon: "seal.fill", requiredLevels: 55),
        .init(id: "apothecary-sign", name: "Apothecary Sign",
              detail: "The apothecary sign is re-carved and gilded.",
              icon: "signpost.right.fill", requiredLevels: 75),
        .init(id: "master-cabinet", name: "Master Cabinet",
              detail: "The whole cabinet, restored end to end.",
              icon: "archivebox.fill", requiredLevels: 100),
    ]

    /// Distinct ladder levels completed. Stars are authoritative; the
    /// sequential unlock count is the floor (level N+1 only unlocks by
    /// completing N), so progress reads correctly even if a star entry
    /// is missing.
    static func completedLevels(stars: [Int: Int], unlocked: Int,
                                totalLevels: Int) -> Int {
        let starred = stars.values.filter { $0 > 0 }.count
        let sequential = min(max(unlocked - 1, 0), totalLevels)
        return min(max(starred, sequential), totalLevels)
    }

    static func restoredPieces(completedLevels: Int) -> [RestorationPiece] {
        pieces.filter { completedLevels >= $0.requiredLevels }
    }

    static func nextPiece(completedLevels: Int) -> RestorationPiece? {
        pieces.first { completedLevels < $0.requiredLevels }
    }

    /// The piece restored by crossing from `before` to `after`
    /// completed levels (the win overlay's restoration line).
    static func newlyRestored(before: Int, after: Int) -> RestorationPiece? {
        pieces.first { before < $0.requiredLevels && after >= $0.requiredLevels }
    }
}
