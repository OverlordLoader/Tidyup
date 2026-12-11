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
    @State private var showCollection = false
    /// Completed-level count when this board opened, so the win
    /// overlay can name a restoration piece this win just restored.
    @State private var completedBefore: Int?
    /// Duplicate-color first-contact note (level 75, the first board
    /// whose config actually deals a duplicate): shown once,
    /// dismissal persists.
    @AppStorage("tidyup.duplicateNoteSeen") private var duplicateNoteSeen = false
    /// The dead-end banner is dismissible until the board changes again.
    @State private var deadEndDismissed = false
    @State private var leavingLevel = false
    /// The win reward a level-up booster was already granted for, so a
    /// replayed win never grants twice.
    @State private var grantedBoosterForReward: UUID?
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    /// Display settings (Color Assistance, fast animations): a mode
    /// change re-renders the board through the scene, same state.
    @ObservedObject private var display = DisplaySettings.shared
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
                CabinetTheme.honeyOak.recessTopColor.ignoresSafeArea()
                if let scene {
                    SpriteView(scene: scene)
                        .accessibilityHidden(true)
                        .ignoresSafeArea()
                    tubeControls(size: geo.size, insets: geo.safeAreaInsets)
                        .ignoresSafeArea()
                }
                VStack(spacing: 0) {
                    hud
                        .frame(height: Self.hudHeight)
                    // The panel is positioned absolutely, not by a
                    // container: every container layout (HStack+Spacer,
                    // ZStack+Color.clear) left it reading 302pt despite
                    // .frame(width: 240) at every layer (runs
                    // 48316784640–48397115700). An explicit .position()
                    // with a fixed frame bypasses the container entirely.
                    GameSidePanel(
                        engine: engine,
                        deadEndDismissed: $deadEndDismissed,
                        onUseBooster: useBooster,
                        onDeadEndExtraBottle: deadEndExtraBottle,
                        onDeadEndUndo: {
                            SoundManager.shared.play(.click)
                            Haptics.tap()
                            if store.consumeBooster(.undo) { engine.undo() }
                        },
                        onDeadEndRestart: {
                            SoundManager.shared.play(.click)
                            Haptics.tap()
                            engine.restart()
                        },
                        onRestart: {
                            SoundManager.shared.play(.click)
                            Haptics.tap()
                            engine.restart()
                        },
                        onOpenCollection: { showCollection = true }
                    )
                    .frame(width: Self.sidePanelWidth,
                           height: geo.size.height - Self.hudHeight)
                    // .position resolves inside the VStack slot, which
                    // already starts below the HUD — adding hudHeight
                    // here double-counted it and pushed the panel 31pt
                    // off the bottom (other-guys review, Dec 11).
                    // Flush to the WINDOW trailing edge, not the safe
                    // area's: the trailing inset is reclaimed for the
                    // cabinet (see playRect), panel width unchanged.
                    .position(x: geo.size.width + geo.safeAreaInsets.trailing
                                - Self.sidePanelWidth / 2,
                              y: (geo.size.height - Self.hudHeight) / 2)
                }
                if duplicateNoteVisible {
                    duplicateColorNote
                }
                if engine.showWinOverlay {
                    winOverlay
                }
            }
            .onAppear {
                if completedBefore == nil {
                    completedBefore = CabinetRestoration.completedLevels(
                        stars: progress.stars, unlocked: progress.unlocked,
                        totalLevels: LevelGenerator.totalLevels)
                }
                SoundManager.shared.enabled = soundOn
                if scene == nil {
                    let s = BoardScene(size: geo.size, engine: engine)
                    s.scaleMode = .resizeFill
                    s.reduceMotion = reduceMotion
                    s.playRect = playRect(for: geo.size, insets: geo.safeAreaInsets)
                    s.safeAreaLeadingInset = geo.safeAreaInsets.leading
                    s.restoredPieceCount = restoredPieceCountNow
                    s.restorationCountProvider = { [progress] in
                        CabinetRestoration.restoredPieces(
                            completedLevels: CabinetRestoration.completedLevels(
                                stars: progress.stars, unlocked: progress.unlocked,
                                totalLevels: LevelGenerator.totalLevels)).count
                    }
                    engine.onEvent = { [weak s] event in s?.handle(event) }
                    scene = s
                }
            }
            .onChange(of: geo.size) { _, newSize in
                scene?.updatePlayRect(playRect(for: newSize, insets: geo.safeAreaInsets))
            }
            .onChange(of: geo.safeAreaInsets) { _, insets in
                scene?.safeAreaLeadingInset = insets.leading
                scene?.updatePlayRect(playRect(for: geo.size, insets: insets))
            }
            // Dismissing the duplicate note releases its reserved
            // strip; the cabinet grows back to full height.
            .onChange(of: duplicateNoteSeen) { _, _ in
                scene?.updatePlayRect(playRect(for: geo.size, insets: geo.safeAreaInsets))
            }
            .onChange(of: progress.stars) { _, _ in refreshRestoration() }
            .onChange(of: progress.unlocked) { _, _ in refreshRestoration() }
            .onChange(of: engine.won) { _, won in
                if !won {
                    // Replay: re-baseline, so "Cabinet restored"
                    // does not repeat on every replay win (r3 R5).
                    completedBefore = CabinetRestoration.completedLevels(
                        stars: progress.stars, unlocked: progress.unlocked,
                        totalLevels: LevelGenerator.totalLevels)
                }
                refreshRestoration()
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
            .onChange(of: display.colorAssistance) { _, _ in scene?.refreshAppearance() }
            .onChange(of: scenePhase) { _, phase in scene?.isPaused = phase != .active }
            .onChange(of: progress.soundEnabled) { _, enabled in
                soundOn = enabled
                SoundManager.shared.enabled = enabled
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showBoosterShop) { BoosterShopView() }
            .sheet(isPresented: $showCollection) { CollectionView() }
            .onChange(of: engine.tubes) { _, _ in deadEndDismissed = false }
            .alert("Out of Magic Pours", isPresented: $showMagicAdOffer) {
                Button("Watch Ad for Free") {
                    AdsManager.shared.showRewarded { earned in
                        if earned {
                            if store.grantRewardedBooster() {
                                requestMagicPour()
                            }
                        } else {
                            store.lastError = "No reward was earned. The ad may be unavailable; you can keep playing and try again later."
                        }
                    }
                }
                Button("Boosters") { showBoosterShop = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Watch a short ad for a free Magic Pour, or check your booster stock.")
            }
            .alert("Tidy Up!", isPresented: Binding(
                get: { (store.lastError != nil || progress.recoveryNotice != nil) && !showSettings },
                set: { if !$0 { store.lastError = nil; progress.acknowledgeRecovery() } })) {
                Button("OK", role: .cancel) { store.lastError = nil; progress.acknowledgeRecovery() }
            } message: { Text(store.lastError ?? progress.recoveryNotice ?? "") }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Restoration pieces earned so far, derived from persisted
    /// progress. Re-read on every progress change (win, replay) so
    /// the board dressing never goes stale (r2 review).
    private var restoredPieceCountNow: Int {
        CabinetRestoration.restoredPieces(
            completedLevels: CabinetRestoration.completedLevels(
                stars: progress.stars, unlocked: progress.unlocked,
                totalLevels: LevelGenerator.totalLevels)).count
    }

    private func refreshRestoration() {
        let count = restoredPieceCountNow
        if scene?.restoredPieceCount != count {
            scene?.restoredPieceCount = count
            scene?.refreshRestoration()
        }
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
                HStack(spacing: 8) {
                    Text(engine.isDaily ? "Daily Challenge" : "Level \(engine.levelNumber)")
                        .font(.headline)
                        .foregroundColor(.white)
                        .accessibilityIdentifier(engine.isDaily ? "daily-title" : "level-title")
                    if engine.isDaily {
                        // Daily identity during play (Package C-L, layout
                        // only): the streak chip displays the store's
                        // existing daily streak — no Daily redesign, no
                        // reward or cadence change.
                        HStack(spacing: 3) {
                            Image(systemName: "flame.fill")
                                .font(.caption)
                                .foregroundColor(Color(hex: 0xFF8A00))
                            Text("\(dailyStore?.dailyStreak ?? 0)-day streak")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.85))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                        .accessibilityIdentifier("daily-streak-chip")
                    }
                }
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
            .accessibilityLabel("Boosters")
            .accessibilityIdentifier("boosters-button")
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
                // Certification is async now (off-main, spinner on
                // the cell); the debit happens only if a certified
                // plan applies. Only a genuine all-miss alerts —
                // a stale drop (board changed meanwhile) is silent.
                engine.shuffle(authorize: { store.consumeBooster(.shuffle) }) { result in
                    if result == .noSafeShuffle {
                        store.lastError = "No safe shuffle found for this board. Try a pour first — shuffling can't help yet."
                    }
                }
            } else { showBoosterShop = true }
        case .extraBottle:
            if engine.extraBottleActive { return }
            if store.extraBottleCount > 0 {
                engine.addExtraBottle(authorize: { store.consumeBooster(.extraBottle) })
            } else { showBoosterShop = true }
        case .magicPour:
            if store.magicPourCount > 0 {
                requestMagicPour()
            } else if engine.canMagicPour {
                if store.removeAds { showBoosterShop = true }
                else { showMagicAdOffer = true }
            }
        }
    }

    /// Magic Pour tap: latched by the engine while the plan
    /// search runs, applied + debited only when it lands, and
    /// always answered — a tap never silently does nothing
    /// (r5 review N1).
    private func requestMagicPour() {
        engine.requestMagicPour(authorize: { store.consumeBooster() }) { applied in
            if !applied {
                store.lastError = "No Magic Pour available for this board yet. Try a pour first — Magic Pour can't help here."
            }
        }
    }

    // MARK: - Win overlay

    /// Landscape-compact: the card must fit a ~393pt-tall screen, so the
    /// action buttons sit in one row and the content scrolls if a level-up
    /// and the daily share link ever stack past the cap.
    private var winOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 10) {
                    Text(engine.isDaily ? "Daily Complete!" : "Level Complete!")
                        .font(.title2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundColor(.white)
                    HStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { i in
                            Image(systemName: i < engine.lastStars ? "star.fill" : "star")
                                .font(.system(size: 32))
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
                                Text("Level Up! You reached Apothecary Level \(reward.newLevel)")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                    .accessibilityIdentifier("level-up-celebration")
                                Text("Reward: +\(reward.levelUpCoins) coins, +1 Magic Pour\(reward.gems > 0 ? ", +\(reward.gems) gems" : "")")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.85))
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    if let piece = newlyRestoredPiece {
                        Label("Cabinet restored: \(piece.name)", systemImage: piece.icon)
                            .font(.subheadline.bold())
                            .foregroundColor(Color(hex: 0xFFD60A))
                            .accessibilityIdentifier("win-restoration")
                    }
                    if engine.lastReward == nil && engine.isDaily {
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
                                .padding(.vertical, 10)
                                .background(Color(hex: 0xFFD60A))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .accessibilityIdentifier("share-daily-result")
                    }
                    HStack(spacing: 12) {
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
                .padding(20)
            }
            .frame(maxHeight: 340)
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

    /// The restoration piece this win crossed, if any.
    private var newlyRestoredPiece: RestorationPiece? {
        guard !engine.isDaily, let before = completedBefore else { return nil }
        let after = CabinetRestoration.completedLevels(
            stars: progress.stars, unlocked: progress.unlocked,
            totalLevels: LevelGenerator.totalLevels)
        return CabinetRestoration.newlyRestored(before: before, after: after)
    }

    /// The duplicate-color note is up: level 75 first contact.
    private var duplicateNoteVisible: Bool {
        engine.levelNumber == 75 && !engine.isDaily
            && LevelGenerator.config(for: engine.levelIndex).duplicates > 0
            && !duplicateNoteSeen && !engine.won
    }

    /// First duplicate-color board (level 75): two tubes share one
    /// color and BOTH must end full. One line, dismissible, shown
    /// once — the board itself is the teacher after that. The
    /// board RESERVES a strip for it (playRect topReserve) instead
    /// of the capsule covering the top liquid band it is teaching
    /// the player to scan (r3 review D2).
    private var duplicateColorNote: some View {
        VStack {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundColor(Color(hex: 0xFFD60A))
                Text("New twist: one color fills two bottles — both must end full.")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .accessibilityIdentifier("duplicate-color-note")
                Button {
                    duplicateNoteSeen = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("Dismiss note")
                .accessibilityIdentifier("duplicate-note-dismiss")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(hex: 0x67412B).opacity(0.95))
            .clipShape(Capsule())
            .padding(.top, Self.hudHeight + 2)
            Spacer()
        }
        // Keep the capsule over the cabinet, never over the panel's
        // currency row (r2 review D5).
        .padding(.trailing, Self.sidePanelWidth + 8)
    }

    private func returnToLevels() {
        // Leaving before winning ends the win streak (see MetaStore).
        // Leaving after a win does nothing.
        engine.endStreakForLeaving()
        if let onLevels { onLevels() } else { dismiss() }
    }

    // MARK: - Landscape geometry

    /// The side panel's fixed width and the HUD's fixed height,
    /// shared with the native geometry checks via BoardGeometry
    /// (r3 review D8: no hand-mirrored formula in tests).
    private static let sidePanelWidth = BoardGeometry.sidePanelWidth
    private static let hudHeight = BoardGeometry.hudHeight

    /// The board's sub-rect inside the full screen, in scene (y-up)
    /// coordinates. The side panel takes the trailing share and the HUD
    /// the top; the board gets the rest. Safe-area insets come from the
    /// GeometryReader, so the panel never sits under the camera cutout
    /// and the tubes never slide under the panel. While the
    /// duplicate-color note is up, its strip is reserved from the
    /// board's top so the capsule never covers liquid.
    private func playRect(for size: CGSize, insets: EdgeInsets) -> CGRect {
        BoardGeometry.playRect(
            safeSize: size,
            leadingInset: insets.leading,
            trailingInset: insets.trailing,
            bottomInset: insets.bottom,
            topReserve: duplicateNoteVisible ? 52 : 0)
    }

    /// Real touch targets and VoiceOver share the same rule entry point. The
    /// scene remains visual only, avoiding separate accessible gameplay rules.
    private func tubeControls(size: CGSize, insets: EdgeInsets) -> some View {
        let layout = BoardLayout(size: size, count: engine.tubes.count,
                                 playRect: playRect(for: size, insets: insets))
        let height = layout.segmentHeight * CGFloat(tubeCapacity) + 30
        return ZStack {
            ForEach(engine.tubes.indices, id: \.self) { index in
                Button { engine.tapTube(index) } label: {
                    Color.clear
                        .frame(width: max(44, layout.width), height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Layout positions are scene (window, y-up) coords;
                // this ZStack ignores the safe area, so convert with
                // the WINDOW height, not the safe-area size.height
                // (the old code shifted every touch target 21pt up
                // on a 16 Pro).
                .position(x: layout.positions[index].x,
                          y: size.height + insets.top + insets.bottom
                            - layout.positions[index].y - height / 2)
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
