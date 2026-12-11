import SwiftUI

/// Coins + gems pill. Shown on the home screen and the level-select
/// screen (`.standard`, deep-plum/candy style) and on the parchment
/// gameplay side panel (`.parchment`: walnut chips, ivory text).
/// Balances are live from MetaStore. Labels and identifiers are the
/// same in both variants — tests assert "Coins 0"/"Gems 0".
struct CurrencyHUD: View {
    enum Variant { case standard, parchment }
    var variant: Variant = .standard
    /// Compact chips for the 168pt gameplay panel (r6): coins +
    /// gems share one row inside 156pt of content width.
    var compact: Bool = false
    @ObservedObject var meta: MetaStore

    var body: some View {
        HStack(spacing: compact ? 5 : 12) {
            chip(icon: "circle.fill", color: .yellow,
                 label: "Coins", value: meta.coins, id: "coins-balance")
            chip(icon: "diamond.fill", color: Color(hex: 0x7DD3FC),
                 label: "Gems", value: meta.gems, id: "gems-balance")
        }
    }

    private func chip(icon: String, color: Color, label: String, value: Int, id: String) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: icon)
                .foregroundColor(color)
                .font(compact ? .caption2 : .caption)
            Text("\(label) \(value)")
                .font(compact ? .caption2.bold() : .subheadline.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundColor(variant == .parchment ? CabinetTheme.honeyOak.ivoryTextColor : .white)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, compact ? 6 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .background(variant == .parchment
                    ? CabinetTheme.honeyOak.walnutColor
                    : Color.white.opacity(0.12))
        .clipShape(Capsule())
    }
}

/// Player level + XP progress toward the next level.
struct LevelProgressView: View {
    @ObservedObject var meta: MetaStore

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "flask.fill")
                    .foregroundColor(Color(hex: 0xFF8A00))
                    .font(.caption)
                Text("Apothecary Level \(meta.playerLevel)")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .accessibilityIdentifier("player-level")
                Spacer()
                Text("\(meta.xpIntoLevel) / \(meta.xpNeededForNextLevel) XP")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("xp-progress-text")
            }
            ProgressView(value: Double(meta.xpIntoLevel),
                         total: Double(meta.xpNeededForNextLevel))
                .tint(Color(hex: 0xFFD60A))
        }
        // No horizontal padding: the view lives only in the sideboard,
        // and the old 40pt inset squeezed the HStack to ~200pt, wrapping
        // the XP text ("0 / 100 XP to Level 2") onto two lines.
    }
}
