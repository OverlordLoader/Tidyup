import SwiftUI

enum Route: Hashable {
    case levels
    case game(Int)
    case daily
}

/// Home is the apothecary cabinet itself (Package C-Design, §4A): a
/// code-drawn wooden cabinet fills the landscape screen — brass plaque
/// logo, a bottle shelf with sliding doors, a wooden-sign Play button —
/// with the level/progress strip, daily cards, and settings row on a
/// sideboard. No flat purple background, no giant title. Every button
/// goes somewhere real, including the cabinet Collection.
struct ContentView: View {
    @State private var path: [Route] = []
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var daily = DailyStore.shared
    @State private var showHowTo = false
    @State private var showSettings = false
    @State private var showStats = false
    @State private var showGift = false
    @State private var showWheel = false
    @State private var showCollection = false
    @State private var soundOn = ProgressStore.shared.soundEnabled

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                ZStack {
                    CabinetBackground()
                    HStack(alignment: .top, spacing: 18) {
                        cabinetColumn
                        sideboardColumn
                    }
                    // Sides use a fixed 16pt leading: the NavigationStack already
                    // insets this content by the safe area, and adding
                    // geo.safeAreaInsets again double-counted it (~124pt
                    // a side on the iPhone 16 Pro), squeezing the HStack
                    // until the parked doors overlapped the sideboard by
                    // ~60pt (run 48286900190). Top/bottom keep the safe
                    // area (small there, and the vertical fit is proven).
                    // Trailing is 8pt (Package C-L): the sideboard's right
                    // edge sits at the trailing safe area plus this
                    // padding, so 8pt closes the empty-wood right margin
                    // toward ~70pt; the door clearance is preserved by
                    // the 192pt shelf compartment (CabinetHomeView).
                    .padding(EdgeInsets(
                        top: max(10, geo.safeAreaInsets.top),
                        leading: 16,
                        bottom: max(10, geo.safeAreaInsets.bottom),
                        trailing: 8))
                    // Currency demotion (Claude #10): the economy is a
                    // compact corner chip, not the sideboard's first
                    // item. It floats over the sideboard's top strip
                    // (the sideboard's content starts 44pt down).
                    CurrencyHUD(meta: meta)
                        .padding(.top, 12)
                        .padding(.trailing, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: .topTrailing)
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .levels:
                    LevelSelectView()
                case .game(let i):
                    GameView(levelIndex: i,
                             onNext: i + 1 < LevelGenerator.totalLevels
                                ? { path = [.levels, .game(i + 1)] } : nil,
                             onLevels: { path = [.levels] })
                        .id(i)
                case .daily:
                    GameView(dailyDef: daily.todayDef(), daily: daily,
                             onDone: { path = [] })
                        .id(DailyStore.dayLabel())
                }
            }
            .sheet(isPresented: $showHowTo) { howToSheet }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showStats) { StatsView() }
            .sheet(isPresented: $showGift) { DailyGiftView() }
            .sheet(isPresented: $showWheel) { DailyWheelView() }
            .sheet(isPresented: $showCollection) { CollectionView() }
        }
        .tint(Color(hex: 0xFFD60A))
        // The game uses dark backgrounds regardless of the device appearance.
        .preferredColorScheme(.dark)
        .onAppear {
            soundOn = ProgressStore.shared.soundEnabled
            SoundManager.shared.enabled = soundOn
        }
        .onChange(of: progress.soundEnabled) { _, enabled in
            soundOn = enabled
            SoundManager.shared.enabled = enabled
        }
    }

    // MARK: - Cabinet column (plaque, shelf, Play)

    private var cabinetColumn: some View {
        VStack(spacing: 12) {
            BrassPlaque()
            CabinetShelf()
            restorationDecorStrip
            // Width-capped (Claude #7): the sign's label ZStack used to
            // stretch to the ~500pt column and render ~2.6x wider than
            // the 192pt shelf above it. At 280pt it reads as a button
            // under the cabinet, not a banner.
            WoodSignButton(
                title: "Play",
                subtitle: "Continue · Level \(progress.unlocked) · \(progress.totalStars)★"
            ) {
                SoundManager.shared.play(.click)
                Haptics.tap()
                path.append(.game(progress.unlocked - 1))
            }
            .accessibilityIdentifier("Play")
            .accessibilityLabel("Play")
            .frame(maxWidth: 280)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Sideboard (economy, progress, daily, settings)

    private var sideboardColumn: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                LevelProgressView(meta: meta)
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .foregroundColor(.yellow)
                        .font(.caption)
                    Text("\(progress.totalStars) stars collected")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.6))
                }
                collectionRow
                dailyRow
                HStack(spacing: 16) {
                    Button("How to play") {
                        SoundManager.shared.play(.click)
                        showHowTo = true
                    }
                    .foregroundColor(.white.opacity(0.85))
                    Button {
                        SoundManager.shared.play(.click)
                        Haptics.tap()
                        showStats = true
                    } label: {
                        Image(systemName: "chart.bar.fill")
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Stats")
                    Button {
                        toggleSound()
                    } label: {
                        Image(systemName: soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(soundOn ? "Mute sound" : "Enable sound")
                    Button {
                        SoundManager.shared.play(.click)
                        Haptics.tap()
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                }
                // Level select, demoted to a secondary control
                // (Claude #9): Play now goes straight to the next
                // unplayed level; the grid lives here instead.
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    path.append(.levels)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.3x3")
                        Text("Browse all levels")
                    }
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.85))
                }
                .accessibilityIdentifier("levels")
                .accessibilityLabel("Levels")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            // Clearance for the CurrencyHUD corner chip floating over
            // the sideboard's top strip (Claude #10).
            .padding(.top, 44)
        }
        .frame(width: 330)
        .background(Color(hex: 0x2A1A0C).opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("home-sideboard")
    }

    private var completedLevels: Int {
        CabinetRestoration.completedLevels(
            stars: progress.stars, unlocked: progress.unlocked,
            totalLevels: LevelGenerator.totalLevels)
    }

    /// Restored pieces as a brass decor strip under the cabinet shelf:
    /// the cabinet visibly gains its pieces as levels are completed.
    /// Locked pieces stay as dim silhouettes so the goal reads too.
    private var restorationDecorStrip: some View {
        HStack(spacing: 8) {
            ForEach(CabinetRestoration.pieces) { piece in
                let restored = completedLevels >= piece.requiredLevels
                Image(systemName: piece.icon)
                    .font(.caption)
                    .foregroundColor(restored
                        ? CabinetTheme.honeyOak.brassLightColor
                        : Color.white.opacity(0.22))
                    .frame(width: 24, height: 24)
                    .background(CabinetTheme.honeyOak.walnutColor
                        .opacity(restored ? 0.95 : 0.4))
                    .clipShape(Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cabinet restoration: \(CabinetRestoration.restoredPieces(completedLevels: completedLevels).count) of \(CabinetRestoration.pieces.count) pieces restored")
        .accessibilityIdentifier("restoration-decor")
    }

    /// Collection entry on the sideboard: restoration progress and
    /// the way into the collection screen.
    private var collectionRow: some View {
        let restored = CabinetRestoration.restoredPieces(completedLevels: completedLevels)
        return Button {
            SoundManager.shared.play(.click)
            Haptics.tap()
            showCollection = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "archivebox.fill")
                    .font(.title3)
                    .foregroundColor(Color(hex: 0x67412B))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Collection")
                        .font(.subheadline.bold())
                        .foregroundColor(Color(hex: 0x2E2118))
                    Text("Cabinet \(restored.count)/\(CabinetRestoration.pieces.count) restored")
                        .font(.caption2)
                        .foregroundColor(Color(hex: 0x2E2118).opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(Color(hex: 0x2E2118).opacity(0.5))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 12)
            .background(Color(hex: 0xF3E5C9))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityIdentifier("collection-button")
        .accessibilityLabel("Collection, cabinet \(restored.count) of \(CabinetRestoration.pieces.count) pieces restored")
    }

    /// Package B daily row: challenge, gift, wheel. Every card shows its
    /// live state (done / day N / spun) and goes somewhere real. Compact
    /// horizontal rows in the sideboard, so all three fit in landscape
    /// alongside the progress strip and the settings row.
    private var dailyRow: some View {
        VStack(spacing: 8) {
            Button {
                SoundManager.shared.play(.click)
                Haptics.tap()
                path.append(.daily)
            } label: {
                dailyCard(icon: "calendar", title: "Daily",
                          detail: daily.hasCompletedToday
                            ? "Done · \(daily.lastDailyStars)★"
                            : "Streak \(daily.dailyStreak) days")
            }
            .accessibilityIdentifier("daily-challenge")
            .accessibilityLabel(daily.hasCompletedToday
                ? "Daily Challenge, completed today with \(daily.lastDailyStars) stars"
                : "Daily Challenge, \(daily.dailyStreak)-day streak")
            Button {
                SoundManager.shared.play(.click)
                Haptics.tap()
                showGift = true
            } label: {
                dailyCard(icon: "gift.fill", title: "Gift",
                          detail: daily.hasClaimedGiftToday
                            ? "Claimed ✓" : "Day \(daily.giftDay) of 7")
            }
            .accessibilityIdentifier("daily-gift")
            .accessibilityLabel(daily.hasClaimedGiftToday
                ? "Daily Gift, already claimed today"
                : "Daily Gift, Day \(daily.giftDay) of 7")
            Button {
                SoundManager.shared.play(.click)
                Haptics.tap()
                showWheel = true
            } label: {
                dailyCard(icon: "circle.dashed", title: "Wheel",
                          detail: daily.hasSpunWheelToday ? "Spun ✓" : "Spin ready")
            }
            .accessibilityIdentifier("bonus-wheel")
            .accessibilityLabel(daily.hasSpunWheelToday
                ? "Bonus Wheel, already spun today"
                : "Bonus Wheel, spin ready")
        }
    }

    private func dailyCard(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(Color(hex: 0x67412B))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundColor(Color(hex: 0x2E2118))
                Text(detail)
                    .font(.caption2)
                    .foregroundColor(Color(hex: 0x2E2118).opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .padding(.horizontal, 12)
        .background(Color(hex: 0xF3E5C9))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func toggleSound() {
        soundOn.toggle()
        ProgressStore.shared.soundEnabled = soundOn
        SoundManager.shared.enabled = soundOn
        if soundOn { SoundManager.shared.play(.click) }
        Haptics.tap()
    }

    private var howToSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                howToRow(number: "1",
                         title: "Tap a tube, then tap another to pour",
                         detail: "The top color flows out in a stream. Watch it land!")
                howToRow(number: "2",
                         title: "Match colors or use an empty tube",
                         detail: "Liquid only pours onto the same color — or into an empty tube.")
                howToRow(number: "3",
                         title: "One color per tube wins",
                         detail: "Fill every tube with a single color to tidy the level. No timers, no failing — undo anytime.")
                Spacer()
            }
            .padding()
            .navigationTitle("How to play")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showHowTo = false }
                }
            }
        }
    }

    private func howToRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(number)
                .font(.title2.bold())
                .foregroundColor(Color(hex: 0x2B1B4D))
                .frame(width: 40, height: 40)
                .background(Color(hex: 0xFFD60A))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundColor(.secondary)
            }
        }
    }
}
