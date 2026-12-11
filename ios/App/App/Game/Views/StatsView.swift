import SwiftUI

/// Stats page (MATCH 19), landscape two-column sheet (Package C-L).
/// Left: the Player card (level, XP bar, coins, gems). Right: the 9
/// stat rows as a compact 2-column grid of stat cards. Footnote below.
/// The two-column layout is sized to fit the landscape sheet; the
/// ScrollView is a safety net if a title wraps. The rows are built
/// non-lazy, so every identifier exists in the tree and the tests'
/// reveal() helper is a no-op here. Every number is real,
/// computed from stored state — no placeholders. Chests opened is 0
/// until the chest system lands in Package E; the counter is already
/// wired in MetaStore. All accessibility identifiers are unchanged.
struct StatsView: View {
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var daily = DailyStore.shared
    @Environment(\.dismiss) private var dismiss

    private var levelsCleared: Int { progress.stars.values.filter { $0 > 0 }.count }
    private var perfectLevels: Int { progress.stars.values.filter { $0 >= 3 }.count }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: 0x17102E).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        HStack(alignment: .top, spacing: 16) {
                            playerCard
                            statsGrid
                        }
                        Text("Coins and gems are earned only by playing. No purchases, no timers, no failing — just tidy.")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }
            .navigationTitle("Stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        SoundManager.shared.play(.click)
                        dismiss()
                    }
                    .foregroundColor(Color(hex: 0xFFD60A))
                }
            }
        }
        .tint(Color(hex: 0xFFD60A))
    }

    private var playerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Player")
                .font(.headline)
                .foregroundColor(.white)
            HStack {
                Text("Player level")
                    .foregroundColor(.white)
                Spacer()
                Text("Level \(meta.playerLevel)")
                    .font(.headline)
                    .foregroundColor(.white)
                    .accessibilityIdentifier("stat-player-level")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(meta.xpIntoLevel) / \(meta.xpNeededForNextLevel) XP to Level \(meta.playerLevel + 1)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ProgressView(value: Double(meta.xpIntoLevel),
                             total: Double(meta.xpNeededForNextLevel))
                    .tint(Color(hex: 0xFFD60A))
            }
            HStack {
                Text("Coins")
                    .foregroundColor(.white)
                Spacer()
                Text("\(meta.coins)")
                    .font(.headline)
                    .foregroundColor(.yellow)
            }
            HStack {
                Text("Gems")
                    .foregroundColor(.white)
                Spacer()
                Text("\(meta.gems)")
                    .font(.headline)
                    .foregroundColor(Color(hex: 0x7DD3FC))
            }
        }
        .padding(14)
        .frame(width: 250)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// Explicit rows, not a LazyVGrid: all 9 cards must exist in the
    /// accessibility tree even if the sheet ever scrolls a little —
    /// a lazy grid would virtualize the bottom row away and the tests'
    /// existence assertions would fail on a short sheet.
    private var statsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                statCard(title: "Levels cleared", value: levelsCleared,
                         id: "stat-levels-cleared")
                statCard(title: "Total stars", value: progress.totalStars,
                         id: "stat-total-stars")
            }
            HStack(spacing: 10) {
                statCard(title: "Perfect levels (3 stars)", value: perfectLevels,
                         id: "stat-perfect-levels")
                statCard(title: "Current win streak", value: meta.currentWinStreak,
                         id: "stat-current-streak")
            }
            HStack(spacing: 10) {
                statCard(title: "Best win streak", value: meta.bestWinStreak,
                         id: "stat-best-streak")
                statCard(title: "Daily streak", value: meta.dailyStreak,
                         id: "stat-daily-streak")
            }
            HStack(spacing: 10) {
                statCard(title: "Daily challenge streak", value: daily.dailyStreak,
                         id: "stat-daily-challenge-streak")
                statCard(title: "Best daily challenge streak", value: daily.bestDailyStreak,
                         id: "stat-best-daily-challenge-streak")
            }
            HStack(spacing: 10) {
                statCard(title: "Chests opened", value: meta.chestsOpened,
                         id: "stat-chests-opened")
                Spacer()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func statCard(title: String, value: Int, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(2)
            Text("\(value)")
                .font(.headline)
                .foregroundColor(.white)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
