import SwiftUI

/// The apothecary cabinet's visual identity (ChatGPT direction, Dec 9):
/// one warm wood-and-parchment world for the startup, the board, and the
/// side panel — the gameplay's purple gradient is gone. A data type, not
/// a bag of literals, so themes CAN be applied later (step 4); only the
/// default honey-oak theme ships now. Stylized premium 2.5D, not
/// photorealistic.
struct CabinetTheme {
    /// The cabinet recess behind the bottles (dark walnut-brown).
    let recessTop: UInt32
    let recessBottom: UInt32
    /// Warm walnut wood for frames and the side-panel buttons.
    let walnut: UInt32
    /// Shelf planks.
    let shelfTop: UInt32
    let shelfBottom: UInt32
    /// Honey-oak highlight for lit wood edges.
    let honeyOak: UInt32
    /// Antique brass for plaques, nails, and accents.
    let brass: UInt32
    /// Parchment UI surfaces (side panel, daily cards).
    let parchment: UInt32
    /// Deeper parchment for cards sitting on parchment.
    let parchmentDeep: UInt32
    /// Sage green for progress fills.
    let sage: UInt32
    /// Warm ivory text on wood; dark text on parchment.
    let ivoryText: UInt32
    let darkText: UInt32

    static let honeyOak = CabinetTheme(
        recessTop: 0x35251E,
        recessBottom: 0x1E130C,
        walnut: 0x67412B,
        shelfTop: 0xAD7847,
        shelfBottom: 0x7A4E26,
        honeyOak: 0xC8965D,
        brass: 0xCAA45E,
        parchment: 0xF3E5C9,
        parchmentDeep: 0xE6D3AC,
        sage: 0x78967A,
        ivoryText: 0xFFF2DD,
        darkText: 0x2E2118
    )

    var recessTopColor: Color { Color(hex: recessTop) }
    var recessBottomColor: Color { Color(hex: recessBottom) }
    var walnutColor: Color { Color(hex: walnut) }
    var shelfTopColor: Color { Color(hex: shelfTop) }
    var shelfBottomColor: Color { Color(hex: shelfBottom) }
    var honeyOakColor: Color { Color(hex: honeyOak) }
    var brassColor: Color { Color(hex: brass) }
    var parchmentColor: Color { Color(hex: parchment) }
    var parchmentDeepColor: Color { Color(hex: parchmentDeep) }
    var sageColor: Color { Color(hex: sage) }
    var ivoryTextColor: Color { Color(hex: ivoryText) }
    var darkTextColor: Color { Color(hex: darkText) }
}
