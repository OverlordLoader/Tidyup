import SwiftUI

/// Stats page (MATCH 19). Every number is real, computed from stored state —
/// no placeholders. Chests opened is 0 until the chest system lands in
/// Package E; the counter is already wired in MetaStore.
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
                List {
                    Section {
                        HStack {
                            Text("Player level")
                                .foregroundColor(.white)
                            Spacer()
                            Text("Level \(meta.playerLevel)")
                                .font(.headline)
                                .foregroundColor(.white)
                                .accessibilityIdentifier("stat-player-level")
                        }
                        HStack {
                            Text("Experience")
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(meta.xpIntoLevel) / \(meta.xpNeededForNextLevel) XP to Level \(meta.playerLevel + 1)")
                                .foregroundColor(.white.opacity(0.7))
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
                    } header: {
                        Text("Player").foregroundColor(.white.opacity(0.6))
                    }

                    Section {
                        statRow(title: "Levels cleared", value: levelsCleared,
                                id: "stat-levels-cleared")
                        statRow(title: "Total stars", value: progress.totalStars,
                                id: "stat-total-stars")
                        statRow(title: "Perfect levels (3 stars)", value: perfectLevels,
                                id: "stat-perfect-levels")
                        statRow(title: "Current win streak", value: meta.currentWinStreak,
                                id: "stat-current-streak")
                        statRow(title: "Best win streak", value: meta.bestWinStreak,
                                id: "stat-best-streak")
                        statRow(title: "Daily streak", value: meta.dailyStreak,
                                id: "stat-daily-streak")
                        statRow(title: "Daily challenge streak", value: daily.dailyStreak,
                                id: "stat-daily-challenge-streak")
                        statRow(title: "Best daily challenge streak", value: daily.bestDailyStreak,
                                id: "stat-best-daily-challenge-streak")
                        statRow(title: "Chests opened", value: meta.chestsOpened,
                                id: "stat-chests-opened")
                    } header: {
                        Text("Stats").foregroundColor(.white.opacity(0.6))
                    }

                    Section {
                        Text("Coins and gems are earned only by playing. No purchases, no timers, no failing — just tidy.")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
                .scrollContentBackground(.hidden)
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

    private func statRow(title: String, value: Int, id: String) -> some View {
        HStack {
            Text(title)
                .foregroundColor(.white)
            Spacer()
            Text("\(value)")
                .font(.headline)
                .foregroundColor(.white)
                .accessibilityIdentifier(id)
        }
    }
}
