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
    @State private var showBoosterShop = false
    /// The dead-end banner is dismissible until the board changes again.
    @State private var deadEndDismissed = false
    @State private var leavingLevel = false
    /// The win reward a level-up booster was already granted for, so a
    /// replayed win never grants twice.
    @State private var grantedBoosterForReward: UUID?
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var meta = MetaStore.shared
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
            .sheet(isPresented: $showBoosterShop) { BoosterShopView() }
            .onChange(of: engine.tubes) { _, _ in deadEndDismissed = false }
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
                SoundManager.shared.play(.click)
                Haptics.tap()
                engine.restart()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Restart")
            .accessibilityHint("Start the level over. Free — no hearts, no cost.")
            .disabled(engine.busy || engine.won)
            Button {
                SoundManager.shared.play(.click)
                Haptics.tap()
                showBoosterShop = true
            } label: {
                Image(systemName: "bag.fill")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Booster Shop")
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

    /// Booster panel (MATCH 7): the five stocked boosters with visible
    /// counts, plus the shop. Restart lives in the HUD now; it stays free.
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let hintText = engine.hintText {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundColor(Color(hex: 0xFFD60A))
                    Text(hintText)
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .accessibilityIdentifier("hint-text")
                    Spacer()
                    Button { engine.clearHint() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 28, height: 28)
                    }
                    .accessibilityLabel("Dismiss hint")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            if engine.deadEnd && !deadEndDismissed {
                deadEndBanner
            }
            HStack(spacing: 6) {
                boosterButton(kind: .undo)
                boosterButton(kind: .hint)
                boosterButton(kind: .shuffle)
                boosterButton(kind: .extraBottle)
                magicButton
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    showBoosterShop = true
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "bag.fill").font(.title2.bold())
                        Text("Shop").font(.caption2.bold())
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Color(hex: 0xFF8A00).opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
                .accessibilityLabel("Booster Shop")
                .accessibilityIdentifier("booster-shop-button")
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 30)
    }

    /// MATCH 8 — the dead-end banner: a real UI state (not a log line) with
    /// the three real outs: spare holder (stock, else coins), Undo, or a
    /// free Restart. Dismissible until the board changes again.
    private var deadEndBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(Color(hex: 0xFFD60A))
                Text("Stuck! No pour can finish this level.")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .accessibilityIdentifier("dead-end-title")
                Spacer()
                Button { deadEndDismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(.white.opacity(0.7))
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("Dismiss stuck banner")
            }
            Text("Undo a move, add a spare bottle, or restart — free.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.85))
            HStack(spacing: 8) {
                Button {
                    deadEndExtraBottle()
                } label: {
                    Text(deadEndBottleLabel)
                        .font(.caption.bold())
                        .foregroundColor(Color(hex: 0x2B1B4D))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0xFFD60A))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(engine.busy || engine.extraBottleActive
                          || (store.extraBottleCount == 0
                              && meta.coins < MetaStore.spareHolderRescueCoins))
                .accessibilityIdentifier("dead-end-extra-bottle")
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    if store.consumeBooster(.undo) { engine.undo() }
                } label: {
                    Text("Undo (\(store.undoCount))")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.22))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(engine.busy || !engine.canUndo || store.undoCount == 0)
                .accessibilityIdentifier("dead-end-undo")
                Button {
                    SoundManager.shared.play(.click)
                    Haptics.tap()
                    engine.restart()
                } label: {
                    Text("Restart · Free")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.22))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(engine.busy)
                .accessibilityIdentifier("dead-end-restart")
            }
        }
        .padding(12)
        .background(Color(hex: 0xB45309))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("dead-end-banner")
    }

    private var deadEndBottleLabel: String {
        if store.extraBottleCount > 0 {
            "Extra Bottle (\(store.extraBottleCount) owned)"
        } else {
            "Extra Bottle · \(MetaStore.spareHolderRescueCoins) coins"
        }
    }

    /// Spare-holder rescue from the banner: stock first, else earned coins.
    private func deadEndExtraBottle() {
        SoundManager.shared.play(.click)
        Haptics.tap()
        guard !engine.extraBottleActive else { return }
        if store.extraBottleCount > 0 {
            if store.consumeBooster(.extraBottle) { engine.addExtraBottle() }
        } else if meta.spendCoins(MetaStore.spareHolderRescueCoins, sink: .spareHolder) {
            engine.addExtraBottle()
        }
    }

    /// One stocked booster button: icon, name, and a visible count badge —
    /// including 0, so the player always sees what they own. Tapping with
    /// stock uses the booster; tapping at 0 opens the shop (a real
    /// destination, never a dead control).
    private func boosterButton(kind: BoosterKind) -> some View {
        let count = store.count(for: kind)
        let disabled: Bool = {
            if engine.busy || engine.won { return true }
            switch kind {
            case .undo: return !engine.canUndo
            case .hint: return isSolved(engine.tubes)
            case .shuffle: return isSolved(engine.tubes)
            case .extraBottle: return engine.extraBottleActive
            case .magicPour: return !engine.canMagicPour
            }
        }()
        return Button {
            useBooster(kind)
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 4) {
                    Image(systemName: kind.icon).font(.title2.bold())
                    Text(kind.name).font(.caption2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(Color.white.opacity(disabled ? 0.06 : 0.16))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .opacity(disabled ? 0.45 : 1)
                Text("\(count)")
                    .font(.caption2.bold())
                    .foregroundColor(Color(hex: 0x2B1B4D))
                    .padding(6)
                    .background(count > 0 ? Color(hex: 0xFFD60A) : Color.white.opacity(0.55))
                    .clipShape(Circle())
                    .offset(x: 8, y: -8)
            }
        }
        .disabled(disabled)
        .accessibilityLabel(kind.name)
        .accessibilityValue("\(count) boosters")
        .accessibilityIdentifier("booster-\(kind.rawValue)")
    }

    /// Tap routing for the stocked boosters. The spend is authorized only
    /// when the booster will actually apply (see GameEngine) — a failed
    /// shuffle or a missing hint never debits stock.
    private func useBooster(_ kind: BoosterKind) {
        SoundManager.shared.play(.click)
        Haptics.tap()
        switch kind {
        case .undo:
            guard engine.canUndo else { return }
            if store.undoCount > 0 {
                if store.consumeBooster(.undo) { engine.undo() }
            } else { showBoosterShop = true }
        case .hint:
            if store.hintCount > 0 {
                _ = engine.useHint(authorize: { store.consumeBooster(.hint) })
            } else { showBoosterShop = true }
        case .shuffle:
            if store.shuffleCount > 0 {
                if !engine.shuffle(authorize: { store.consumeBooster(.shuffle) }) {
                    store.lastError = "No safe shuffle found for this board. Try a pour first — shuffling can't help yet."
                }
            } else { showBoosterShop = true }
        case .extraBottle:
            if engine.extraBottleActive { return }
            if store.extraBottleCount > 0 {
                engine.addExtraBottle(authorize: { store.consumeBooster(.extraBottle) })
            } else { showBoosterShop = true }
        case .magicPour:
            if store.magicPourCount > 0 {
                engine.magicPour(authorize: { store.consumeBooster() })
            } else if engine.canMagicPour {
                if store.removeAds { showSettings = true }
                else { showMagicAdOffer = true }
            }
        }
    }

    /// Magic Pour booster: uses an owned booster, or offers a rewarded ad.
    /// Same stocked-button look as the other four, kept separate because
    /// its out-of-stock path is the ad offer (or Settings for Remove Ads
    /// owners), not the coin shop.
    private var magicButton: some View {
        let disabled = !engine.canMagicPour
        return Button {
            useBooster(.magicPour)
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 4) {
                    Image(systemName: BoosterKind.magicPour.icon).font(.title2.bold())
                    Text("Magic").font(.caption2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(Color.white.opacity(disabled ? 0.06 : 0.16))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .opacity(disabled ? 0.45 : 1)
                Text("\(store.magicPourCount)")
                    .font(.caption2.bold())
                    .foregroundColor(Color(hex: 0x2B1B4D))
                    .padding(6)
                    .background(store.magicPourCount > 0 ? Color(hex: 0xFFD60A) : Color.white.opacity(0.55))
                    .clipShape(Circle())
                    .offset(x: 8, y: -8)
            }
        }
        .disabled(disabled)
        .accessibilityLabel("Magic Pour")
        .accessibilityValue("\(store.magicPourCount) boosters")
        .accessibilityIdentifier("booster-magicPour")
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

    /// Share text for the daily result: stars, pours, hints, and the daily
    /// streak. No solution, no spoilers.
    private var dailyShareText: String {
        let stars = String(repeating: "⭐", count: engine.lastStars)
        let streak = dailyStore?.dailyStreak ?? 0
        return "Tidy Up! Daily \(DailyStore.dayLabel()): \(stars) in \(engine.moves) pours, \(engine.hintsUsed) hints, 🔥 \(streak)-day streak. Can you beat it?"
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
