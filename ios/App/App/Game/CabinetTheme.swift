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
    /// Dark underside of a shelf plank / deep walnut for doors.
    let darkWalnut: UInt32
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
    /// Home background gradient (dark walnut, top -> bottom).
    let backgroundTop: UInt32
    let backgroundMid: UInt32
    let backgroundBottom: UInt32
    /// Warm lantern light cast from above.
    let warmLight: UInt32
    /// Brass gradient stops for plaques, knobs, and nails.
    let brassLight: UInt32
    let brassMid: UInt32
    let brassDeep: UInt32
    let brassPale: UInt32
    let brassDark: UInt32
    /// Deep wood for engraved text, sign borders, shelf interiors.
    let deepWood: UInt32
    /// Darkest wood for door strokes.
    let edgeWood: UInt32
    /// Cork stopper gradient.
    let corkLight: UInt32
    let corkDark: UInt32
    /// Shelf-compartment interior top.
    let shelfInteriorTop: UInt32
    /// Shelf plank gradient.
    let plankLight: UInt32
    let plankDark: UInt32
    /// Cabinet door gradient.
    let doorTop: UInt32
    /// Wooden Play-sign gradient.
    let signTop: UInt32
    let signBottom: UInt32
    /// Apothecary glass tint: faint green cast, not neutral white.
    let glassTint: UInt32

    static let honeyOak = CabinetTheme(
        recessTop: 0x4A3423,
        recessBottom: 0x2E1D12,
        walnut: 0x67412B,
        shelfTop: 0xAD7847,
        shelfBottom: 0x7A4E26,
        darkWalnut: 0x4A2C12,
        honeyOak: 0xC8965D,
        brass: 0xCAA45E,
        // r6 review: cream panel was the brightest slab in the
        // frame (~27%, eye lands on chrome). Warm wood tan now;
        // darkText still reads on it.
        parchment: 0xC9A86A,
        // r7 review: A9824F put muted captions at 2.65:1.
        // C09A63 + muted at 0.85 opacity = 4.61:1 (AA); full
        // darkText on it is 5.97:1.
        parchmentDeep: 0xC09A63,
        sage: 0x78967A,
        ivoryText: 0xFFF2DD,
        darkText: 0x2E2118,
        backgroundTop: 0x4A2E17,
        backgroundMid: 0x33200F,
        backgroundBottom: 0x241608,
        warmLight: 0xFFB85C,
        brassLight: 0xF4D47C,
        brassMid: 0xD9A441,
        brassDeep: 0x8C6A1F,
        brassPale: 0xE9C25E,
        brassDark: 0x6B4E12,
        deepWood: 0x3A2410,
        edgeWood: 0x2A1A0C,
        corkLight: 0xD9B380,
        corkDark: 0xA67C4A,
        shelfInteriorTop: 0x5A3A1E,
        plankLight: 0x9A6A35,
        plankDark: 0x6B4423,
        doorTop: 0x7A4A21,
        signTop: 0x8A5A2B,
        signBottom: 0x5C3413,
        glassTint: 0xBFD9C0
    )

    var recessTopColor: Color { Color(hex: recessTop) }
    var recessBottomColor: Color { Color(hex: recessBottom) }
    var walnutColor: Color { Color(hex: walnut) }
    var shelfTopColor: Color { Color(hex: shelfTop) }
    var shelfBottomColor: Color { Color(hex: shelfBottom) }
    var darkWalnutColor: Color { Color(hex: darkWalnut) }
    var honeyOakColor: Color { Color(hex: honeyOak) }
    var brassColor: Color { Color(hex: brass) }
    var parchmentColor: Color { Color(hex: parchment) }
    var parchmentDeepColor: Color { Color(hex: parchmentDeep) }
    var sageColor: Color { Color(hex: sage) }
    var ivoryTextColor: Color { Color(hex: ivoryText) }
    var darkTextColor: Color { Color(hex: darkText) }
    var backgroundTopColor: Color { Color(hex: backgroundTop) }
    var backgroundMidColor: Color { Color(hex: backgroundMid) }
    var backgroundBottomColor: Color { Color(hex: backgroundBottom) }
    var warmLightColor: Color { Color(hex: warmLight) }
    var brassLightColor: Color { Color(hex: brassLight) }
    var brassMidColor: Color { Color(hex: brassMid) }
    var brassDeepColor: Color { Color(hex: brassDeep) }
    var brassPaleColor: Color { Color(hex: brassPale) }
    var brassDarkColor: Color { Color(hex: brassDark) }
    var deepWoodColor: Color { Color(hex: deepWood) }
    var edgeWoodColor: Color { Color(hex: edgeWood) }
    var corkLightColor: Color { Color(hex: corkLight) }
    var corkDarkColor: Color { Color(hex: corkDark) }
    var shelfInteriorTopColor: Color { Color(hex: shelfInteriorTop) }
    var plankLightColor: Color { Color(hex: plankLight) }
    var plankDarkColor: Color { Color(hex: plankDark) }
    var doorTopColor: Color { Color(hex: doorTop) }
    var signTopColor: Color { Color(hex: signTop) }
    var signBottomColor: Color { Color(hex: signBottom) }
    var glassTintColor: Color { Color(hex: glassTint) }
}
