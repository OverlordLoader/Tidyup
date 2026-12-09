import SwiftUI
import SpriteKit

// MARK: - Color helpers

extension UIColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }

    func darkened(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: max(r - amount, 0), green: max(g - amount, 0),
                       blue: max(b - amount, 0), alpha: a)
    }

    func lightened(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: min(r + amount, 1), green: min(g + amount, 1),
                       blue: min(b + amount, 1), alpha: a)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0)
    }
}

// MARK: - Game palette

/// One liquid color. Candy-bright so every pour reads instantly.
struct GameColor: Identifiable, Equatable, Hashable {
    let id: Int
    let name: String
    let hex: UInt32

    var swiftUIColor: Color { Color(hex: hex) }
    var skColor: SKColor { SKColor(hex: hex) }
    var darkSK: SKColor { SKColor(hex: hex).darkened(0.30) }
    var lightSK: SKColor { SKColor(hex: hex).lightened(0.38) }
}

enum Palette {
    /// Names come from ColorCatalog (Models.swift) — the single source of
    /// truth shared with the engine and the tests. Hexes live here.
    ///
    /// Reconciled 10-color table (ChatGPT liquid direction, Dec 9):
    /// the 8 named hues map onto the 8 closest ids, and the two ids no
    /// ladder level uses (8 Bubblegum, 9 Lagoon — levels top out at 8
    /// colors) get two further distinguishable hues. Bubblegum is a
    /// vivid magenta (#E0218A, hue ~322) — apart from Rose (345, lighter)
    /// and Amethyst (272); Lagoon is a deep teal (#007A8C, lightness
    /// ~27%) — apart from Jade (172, mid) and Sky (200, light) by hue
    /// and lightness both. The startup shelf pairs each new hue with its
    /// nearest neighbor (Cherry/Bubblegum, Mint/Lagoon) so the screenshot
    /// proves them apart; level 50 shows ids 0-7.
    static let all: [GameColor] = {
        let hexes: [UInt32] = [
            0xEF527D, 0xF39A32, 0xF5D547, 0x7BC64D, 0x19B9A6,
            0x49B6ED, 0x6269DC, 0xA368E4, 0xE0218A, 0x007A8C,
        ]
        precondition(ColorCatalog.names.count == hexes.count,
                     "ColorCatalog names and Palette hexes must match")
        return zip(ColorCatalog.names, hexes).enumerated().map { index, pair in
            GameColor(id: index, name: pair.0, hex: pair.1)
        }
    }()

    static func color(id: Int) -> GameColor {
        all[id % all.count]
    }
}
