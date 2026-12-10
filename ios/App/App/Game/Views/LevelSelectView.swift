import SwiftUI

/// Landscape level select (Package C-L): the cabinet-wood background,
/// a compact header row (economy + stars total), and a WIDER grid —
/// 8 columns of compact cells, all 50 levels reachable by scrolling.
/// The purple-gradient vertical layout is gone; the identifiers
/// (`level-N`), the lock cells, the Stats/Settings toolbar buttons,
/// and the "/ 150" stars total text are unchanged.
struct LevelSelectView: View {
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @State private var showSettings = false
    @State private var showStats = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 8)

    var body: some View {
        ZStack {
            CabinetBackground()
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        CurrencyHUD(meta: meta)
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill").foregroundColor(.yellow)
                            Text("\(progress.totalStars) / \(LevelGenerator.totalLevels * 3)")
                                .font(.headline)
                                .foregroundColor(.white)
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(0..<LevelGenerator.totalLevels, id: \.self) { i in
                            levelCell(i)
                        }
                    }
                }
                .padding(.horizontal)
                // Header clearance (Package C-L follow-up): this
                // ScrollView's content renders from the very top of the
                // window, under the translucent navigation bar — the
                // header row measured y 5–30pt, inside the 0–32pt
                // compact-landscape bar band, so the system back button
                // sat on top of the Coins pill. 44pt of top padding
                // puts the row below the bar (12pt clear); the grid
                // below just scrolls. If the content is ever inset
                // normally instead, this is only extra top margin.
                .padding(.top, 44)
                .padding(.bottom, 12)
            }
        }
        .navigationTitle("Levels")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    showStats = true
                } label: {
                    Image(systemName: "chart.bar.fill")
                        .foregroundColor(.white.opacity(0.85))
                }
                .accessibilityLabel("Stats")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .foregroundColor(.white.opacity(0.85))
                }
                .accessibilityLabel("Settings")
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showStats) { StatsView() }
        .tint(Color(hex: 0xFFD60A))
    }

    @ViewBuilder
    private func levelCell(_ i: Int) -> some View {
        if i < progress.unlocked {
            NavigationLink(value: Route.game(i)) {
                VStack(spacing: 4) {
                    Text("\(i + 1)")
                        .font(.headline)
                        .foregroundColor(.white)
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { s in
                            Image(systemName: s < progress.stars(for: i) ? "star.fill" : "star")
                                .font(.system(size: 9))
                                .foregroundColor(.yellow)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.14)))
            }
            .accessibilityIdentifier("level-\(i + 1)")
            .accessibilityLabel("Level \(i + 1), \(progress.stars(for: i)) stars")
        } else {
            Image(systemName: "lock.fill")
                .foregroundColor(.white.opacity(0.35))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
        }
    }
}
