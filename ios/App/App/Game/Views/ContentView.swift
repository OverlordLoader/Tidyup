import SwiftUI

enum Route: Hashable {
    case levels
    case game(Int)
    case daily
}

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
    @State private var soundOn = ProgressStore.shared.soundEnabled

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                LinearGradient(colors: [Color(hex: 0x2B1B4D), Color(hex: 0x17102E)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                GeometryReader { geometry in
                  ScrollView {
                   VStack(spacing: 24) {
                    Spacer()
                    TitleTubesView()
                    Text("Tidy Up!")
                        .font(.system(size: 56, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                    Text("Sort the rainbow. Clear your mind.")
                        .foregroundColor(.white.opacity(0.75))
                    CurrencyHUD(meta: meta)
                    Spacer()
                    Button {
                        SoundManager.shared.play(.click)
                        Haptics.tap()
                        path.append(.levels)
                    } label: {
                        Text("Play")
                            .font(.title2.bold())
                            .foregroundColor(Color(hex: 0x2B1B4D))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color(hex: 0xFFD60A))
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                    }
                    .padding(.horizontal, 40)
                    dailyRow
                    HStack(spacing: 28) {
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
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .foregroundColor(.yellow)
                            .font(.caption)
                        Text("\(progress.totalStars) stars collected")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                    }
                    LevelProgressView(meta: meta)
                    Spacer()
                }
                .frame(minHeight: max(0, geometry.size.height - 32))
                .padding()
                  }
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

    /// Package B daily row: challenge, gift, wheel. Every card shows its
    /// live state (done / day N / spun) and goes somewhere real.
    private var dailyRow: some View {
        HStack(spacing: 10) {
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
        .padding(.horizontal, 40)
    }

    private func dailyCard(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(Color(hex: 0xFFD60A))
            Text(title)
                .font(.subheadline.bold())
                .foregroundColor(.white)
            Text(detail)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .background(Color.white.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 18))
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

/// Decorative mini tubes for the title screen.
struct TitleTubesView: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            miniTube(colors: [0, 1, 2, 3])
            miniTube(colors: [4, 5, 6, 7]).offset(y: -12)
            miniTube(colors: [8, 9, 0, 1])
        }
    }

    private func miniTube(colors: [Int]) -> some View {
        VStack(spacing: 3) {
            ForEach(colors.reversed(), id: \.self) { c in
                RoundedRectangle(cornerRadius: 6)
                    .fill(Palette.color(id: c).swiftUIColor)
                    .frame(width: 44, height: 22)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.5), lineWidth: 4)
        )
    }
}
