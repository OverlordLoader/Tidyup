import SwiftUI
import SpriteKit

struct GameView: View {
    let levelIndex: Int
    let onNext: (() -> Void)?
    let onLevels: (() -> Void)?
    /// Set for the Daily Challenge board: the store behind the streak/share
    /// text, and the action that returns home when the daily is done.
    private let dailyStore: DailyStore?
    private let onDailyDone: (() -> Void)?

    @StateObject private var engine: GameEngine
    @State private var scene: BoardScene?
    @State private var soundOn: Bool
    @State private var showSettings = false
    @State private var showMagicAdOffer = false
    @State private var showRewindAdOffer = false
    @State private var leavingLevel = false
    /// The win reward a level-up booster was already granted for, so a
    /// replayed win never grants twice.
    @State private var grantedBoosterForReward: UUID?
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var progress = ProgressStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    init(levelIndex: Int, onNext: (() -> Void)? = nil, onLevels: (() -> Void)? = nil) {
        self.levelIndex = levelIndex
        self.onNext = onNext
        self.onLevels = onLevels
        self.dailyStore = nil
        self.onDailyDone = nil
        _engine = StateObject(wrappedValue: GameEngine(levelIndex: levelIndex))
        _soundOn = State(initialValue: ProgressStore.shared.soundEnabled)
    }

    /// Daily Challenge board: same board for everyone today (UTC-date seed).
    init(dailyDef: LevelDef, daily: DailyStore, onDone: (() -> Void)? = nil) {
        self.levelIndex = -1
        self.onNext = nil
        self.onLevels = nil
        self.dailyStore = daily
        self.onDailyDone = onDone
        _engine = StateObject(wrappedValue: GameEngine(dailyDef: dailyDef, daily: daily))
        _soundOn = State(initialValue: ProgressStore.shared.soundEnabled)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x17102E).ignoresSafeArea()
                if let scene {
                    SpriteView(scene: scene)
                        .accessibilityHidden(true)
                    tubeControls(size: geo.size)
                }
                VStack(spacing: 0) {
                    hud
                    Spacer(minLength: 0)
                    bottomBar
                }
                if engine.showWinOverlay {
                    winOverlay
                }
            }
            .onAppear {
                SoundManager.shared.enabled = soundOn
                if scene == nil {
                    let s = BoardScene(size: geo.size, engine: engine)
                    s.scaleMode = .resizeFill
                    s.reduceMotion = reduceMotion
                    engine.onEvent = { [weak s] event in s?.handle(event) }
                    scene = s
                }
            }
            .onChange(of: engine.won) { _, won in
                if won {
                    AdsManager.shared.recordLevelCompleted()
                    // Level-up pays one Magic Pour booster, granted once per
                    // win reward through the store's earned (never bought) path.
                    if let reward = engine.lastReward, reward.boosterDue,
                       grantedBoosterForReward != reward.id,
                       store.grantEarnedBooster() {
                        grantedBoosterForReward = reward.id
                    }
                }
            }
            .onChange(of: reduceMotion) { _, value in scene?.reduceMotion = value }
            .onChange(of: scenePhase) { _, phase in scene?.isPaused = phase != .active }
            .onChange(of: progress.soundEnabled) { _, enabled in
                soundOn = enabled
                SoundManager.shared.enabled = enabled
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("Out of Magic Pours", isPresented: $showMagicAdOffer) {
                Button("Watch Ad for Free") {
                    AdsManager.shared.showRewarded { earned in
                        if earned {
                            if store.grantRewardedBooster() {
                                engine.magicPour(authorize: { store.consumeBooster() })
                            }
                        } else {
                            store.lastError = "No reward was earned. The ad may be unavailable; you can keep playing and try again later."
                        }
                    }
                }
                Button("Get More") { showSettings = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Watch a short ad for a free Magic Pour, or grab a 5-pack in Settings.")
            }
            .alert("Second Chance", isPresented: $showRewindAdOffer) {
                Button("Watch Ad") {
                    AdsManager.shared.showRewarded { earned in
                        if earned { engine.undo(count: 3) }
                        else { store.lastError = "No reward was earned. You can still use free Undo." }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Watch a short ad to undo your last 3 moves at once.")
            }
            .alert("Tidy Up!", isPresented: Binding(
                get: { (store.lastError != nil || progress.recoveryNotice != nil) && !showSettings },
                set: { if !$0 { store.lastError = nil; progress.acknowledgeRecovery() } })) {
                Button("OK", role: .cancel) { store.lastError = nil; progress.acknowledgeRecovery() }
            } message: { Text(store.lastError ?? progress.recoveryNotice ?? "") }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - HUD

    private var hud: some View {
        HStack {
            Button {
                SoundManager.shared.play(.click)
                Haptics.tap()
                returnToLevels()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title2.bold())
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Back to levels")
            Spacer()
            VStack(spacing: 2) {
                Text(engine.isDaily ? "Daily Challenge" : "Level \(engine.levelNumber)")
                    .font(.headline)
                    .foregroundColor(.white)
                    .accessibilityIdentifier(engine.isDaily ? "daily-title" : "level-title")
                Text(engine.isDaily
                     ? "\(DailyStore.dayLabel()) · Moves \(engine.moves) · Par \(engine.par)"
                     : "Moves \(engine.moves) · Par \(engine.par)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }
            Spacer()
            Button {
                soundOn.toggle()
                ProgressStore.shared.soundEnabled = soundOn
                SoundManager.shared.enabled = soundOn
                if soundOn { SoundManager.shared.play(.click) }
                Haptics.tap()
            } label: {
                Image(systemName: soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }
            .accessibilityLabel(soundOn ? "Mute sound" : "Enable sound")
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    // MARK: - Bottom controls

    private var bottomBar: some View {
        HStack(spacing: 8) {
            controlButton(icon: "arrow.uturn.backward", label: "Undo",
                          disabled: !engine.canUndo) { engine.undo() }
            magicButton
            controlButton(icon: "arrow.counterclockwise.circle", label: "Rewind",
                          disabled: !engine.canUndo) {
                if store.removeAds { engine.undo(count: 3) }
                else { showRewindAdOffer = true }
            }
            controlButton(icon: "arrow.counterclockwise", label: "Restart",
                          disabled: engine.busy || engine.won) { engine.restart() }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 30)
    }

    /// Magic Pour booster: uses an owned booster, or offers a rewarded ad.
    private var magicButton: some View {
        let disabled = !engine.canMagicPour
        return Button {
            SoundManager.shared.play(.click)
            Haptics.tap()
            if store.magicPourCount > 0 {
                engine.magicPour(authorize: { store.consumeBooster() })
            } else if engine.canMagicPour {
                if store.removeAds { showSettings = true }
                else { showMagicAdOffer = true }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 4) {
                    Image(systemName: "wand.and.stars").font(.title2.bold())
                    Text("Magic").font(.caption.bold())
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(Color.white.opacity(disabled ? 0.06 : 0.16))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .opacity(disabled ? 0.45 : 1)
                if store.magicPourCount > 0 {
                    Text("\(store.magicPourCount)")
                        .font(.caption2.bold())
                        .foregroundColor(Color(hex: 0x2B1B4D))
                        .padding(6)
                        .background(Color(hex: 0xFFD60A))
                        .clipShape(Circle())
                        .offset(x: 8, y: -8)
                }
            }
        }
        .disabled(disabled)
        .accessibilityLabel("Magic Pour")
        .accessibilityValue("\(store.magicPourCount) boosters")
        .accessibilityHint(disabled ? "No safe completion is available. Try another pour or Undo." : "Completes a tube using legal pours.")
    }

    private func controlButton(icon: String, label: String, disabled: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title2.bold())
                Text(label).font(.caption.bold())
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.white.opacity(disabled ? 0.06 : 0.16))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .opacity(disabled ? 0.45 : 1)
        }
        .disabled(disabled)
    }

    // MARK: - Win overlay

    private var winOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                Text(engine.isDaily ? "Daily Complete!" : "Level Complete!")
                    .font(.title.bold())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .foregroundColor(.white)
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: i < engine.lastStars ? "star.fill" : "star")
                            .font(.system(size: 40))
                            .foregroundColor(.yellow)
                    }
                }
                Text("Moves: \(engine.moves) · Par: \(engine.par)")
                    .foregroundColor(.white.opacity(0.8))
                if let reward = engine.lastReward {
                    Text(reward.xp > 0
                         ? "+\(reward.baseCoins + reward.streakBonus) coins, +\(reward.xp) XP"
                         : "+\(reward.baseCoins + reward.streakBonus) coins")
                        .font(.subheadline.bold())
                        .foregroundColor(Color(hex: 0xFFD60A))
                        .accessibilityIdentifier("win-reward")
                    if reward.leveledUp {
                        VStack(spacing: 4) {
                            Text("Level Up! You reached Level \(reward.newLevel)")
                                .font(.headline)
                                .foregroundColor(.white)
                                .accessibilityIdentifier("level-up-celebration")
                            Text("Reward: +\(reward.levelUpCoins) coins, +1 Magic Pour\(reward.gems > 0 ? ", +\(reward.gems) gems" : "")")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.85))
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                } else if engine.isDaily {
                    // Replay after today's daily was already completed: stars
                    // still count, but the reward was paid once only.
                    Text("Already claimed today — replay for fun, no extra reward.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("daily-replay-note")
                }
                if engine.isDaily {
                    // Shareable result: stars/pours/hints/streak, never the
                    // solution (no spoilers). Text only, no account, offline.
                    ShareLink(item: dailyShareText) {
                        Label("Share Result", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .foregroundColor(Color(hex: 0x2B1B4D))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Color(hex: 0xFFD60A))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .accessibilityIdentifier("share-daily-result")
                }
                VStack(spacing: 12) {
                    Button("Replay") { engine.restart() }
                        .buttonStyle(WinButtonStyle())
                    if onNext != nil {
                        Button("Next") {
                            guard !leavingLevel else { return }
                            leavingLevel = true
                            SoundManager.shared.play(.click)
                            AdsManager.shared.showInterstitialIfDue { onNext?() }
                        }
                        .buttonStyle(WinButtonStyle(primary: true))
                    }
                    Button("Levels") {
                        guard !leavingLevel else { return }
                        leavingLevel = true
                        SoundManager.shared.play(.click)
                        if engine.isDaily {
                            onDailyDone?()
                        } else {
                            AdsManager.shared.showInterstitialIfDue { returnToLevels() }
                        }
                    }
                    .buttonStyle(WinButtonStyle())
                }
                .disabled(leavingLevel)
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 24).fill(Color(hex: 0x2B1B4D)))
            .padding(.horizontal, 20)
        }
        .transition(.scale.combined(with: .opacity))
    }

    /// Share text for the daily result: stars, pours, hints (0 — no hint
    /// booster exists yet), and the daily streak. No solution, no spoilers.
    private var dailyShareText: String {
        let stars = String(repeating: "⭐", count: engine.lastStars)
        let streak = dailyStore?.dailyStreak ?? 0
        return "Tidy Up! Daily \(DailyStore.dayLabel()): \(stars) in \(engine.moves) pours, 0 hints, 🔥 \(streak)-day streak. Can you beat it?"
    }

    private func returnToLevels() {
        // Leaving before winning ends the win streak (see MetaStore).
        // Leaving after a win does nothing.
        engine.endStreakForLeaving()
        if let onLevels { onLevels() } else { dismiss() }
    }

    /// Real touch targets and VoiceOver share the same rule entry point. The
    /// scene remains visual only, avoiding separate accessible gameplay rules.
    private func tubeControls(size: CGSize) -> some View {
        let layout = BoardLayout(size: size, count: engine.tubes.count)
        let height = layout.segmentHeight * CGFloat(tubeCapacity) + 30
        return ZStack {
            ForEach(engine.tubes.indices, id: \.self) { index in
                Button { engine.tapTube(index) } label: {
                    Color.clear
                        .frame(width: max(44, layout.width), height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: layout.positions[index].x,
                          y: size.height - layout.positions[index].y - height / 2)
                .disabled(engine.busy || engine.won)
                .accessibilityLabel(tubeDescription(index))
                .accessibilityIdentifier("tube-\(index)")
                .accessibilityAddTraits(engine.selected == index ? .isSelected : [])
            }
        }
    }

    private func tubeDescription(_ index: Int) -> String {
        let tube = engine.tubes[index]
        let colors = tube.segments.reversed().map { Palette.color(id: $0).name }.joined(separator: ", ")
        return "Tube \(index + 1), \(tube.isEmpty ? "empty" : "top to bottom: " + colors)\(tube.isComplete ? ", complete" : "")"
    }
}

struct WinButtonStyle: ButtonStyle {
    var primary: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundColor(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(primary ? Color(hex: 0xFF8A00) : Color.white.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}
