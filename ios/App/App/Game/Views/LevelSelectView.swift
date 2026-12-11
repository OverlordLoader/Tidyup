import SwiftUI

/// Landscape level select (Package C-L): the cabinet-wood background,
/// a compact header row (economy + stars total), and a WIDER grid —
/// 8 columns of compact cells, all 100 levels reachable by scrolling.
/// The purple-gradient vertical layout is gone; the identifiers
/// (`level-N`), the lock cells, the Stats/Settings toolbar buttons,
/// and the stars total text ("/ 300" since the density extension)
/// are unchanged in shape.
struct LevelSelectView: View {
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @State private var showSettings = false
    @State private var showStats = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 8)

    var body: some View {
        // Header clearance (Package C-L follow-up, third attempt):
        // the first two fixes both failed in CI for the same reason —
        // nothing in this view is laid out below the nav bar on its
        // own. 44pt of top padding on the scroll content did not clear
        // it (run 48449546586 attempt 2), and neither did moving the
        // header into a VStack inside the ZStack (run 48456895480):
        // the assertion measured back (0, 0, 130, 44) against coins
        // text (110, -2, 54, 18) — the header still sat at the window
        // top, its text 2pt above the screen edge. So the layout is
        // made explicit instead of relying on safe-area propagation:
        // a GeometryReader pins the column to the exact window height
        // (no ZStack centring of an oversized child can shift it up),
        // and the header carries 60pt of top padding — the measured
        // 44pt bar plus 8pt clearance plus 8pt margin for the stack
        // sitting high. The grid below just scrolls.
        GeometryReader { geo in
            VStack(spacing: 0) {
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
                .padding(.horizontal)
                .padding(.top, 60)
                .padding(.bottom, 10)
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(0..<LevelGenerator.totalLevels, id: \.self) { i in
                            levelCell(i)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 12)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background(CabinetBackground())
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
