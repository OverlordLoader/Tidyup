import SwiftUI

/// The landscape gameplay side panel (Package C): the continuous-play hook
/// visible DURING play — economy, streak, level/XP progress, next unlock,
/// and booster counts — plus the quest-progress slot Package F will fill.
/// The dead-end card and the hint card live here too, in flow, so they
/// never cover the board or the panel's other sections. No fake quest
/// data: the slot is an explicitly empty container.
struct GameSidePanel: View {
    @ObservedObject var engine: GameEngine
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    @Binding var deadEndDismissed: Bool
    var onUseBooster: (BoosterKind) -> Void
    var onDeadEndExtraBottle: () -> Void
    var onDeadEndUndo: () -> Void
    var onDeadEndRestart: () -> Void
    var onOpenShop: () -> Void

    // Parchment treatment (CabinetTheme.honeyOak): the mock's parchment
    // panel with dark text. The dead-end card keeps its orange + white.
    private let parchment = CabinetTheme.honeyOak.parchmentColor
    private let parchmentDeep = CabinetTheme.honeyOak.parchmentDeepColor
    private let darkText = CabinetTheme.honeyOak.darkTextColor
    private let mutedText = CabinetTheme.honeyOak.darkTextColor.opacity(0.65)
    private let walnut = CabinetTheme.honeyOak.walnutColor
    private let ivoryText = CabinetTheme.honeyOak.ivoryTextColor
    private let sage = CabinetTheme.honeyOak.sageColor

    var body: some View {
        // The width is set HERE on the VStack itself, not only on the
        // GameSidePanel wrapper in GameView: the wrapper's
        // .frame(minWidth:maxWidth:) + .clipped() left the panel reading
        // 302pt (run 48383288823), because the "side-panel" AX element
        // is this VStack and its width comes from its own content, not
        // from the wrapper's frame. Capping this VStack at 240 is what
        // actually bounds it.
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if engine.deadEnd && !deadEndDismissed {
                        deadEndCard
                    }
                    if let hintText = engine.hintText {
                        hintCard(hintText)
                    }
                    economyRow
                    progressCard
                    boosterGrid
                    questSlot
                }
                // The content width is capped at the panel width minus its
                // padding, and fixedSize(horizontal: false) makes the
                // VStack take the proposed width instead of reporting its
                // children's ideal width upward. (The ~302pt panel in
                // runs 48316784640–48400735010 was NOT a wide ideal —
                // see the scroll-indicator note below: it was the
                // displaced scroll-bar AX frame. The cap stays because
                // the content genuinely fits 240pt.)
                .frame(width: 228)
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
            }
            // The ScrollView is load-bearing for accessibility: it is the
            // barrier that keeps the panel's children on their own
            // identifiers. Without it the children inherit "side-panel"
            // (run 48363115643: coins-balance/gems-balance/etc. all read
            // as side-panel). Never remove it for a layout experiment.
            // Scroll indicators are HIDDEN on purpose — they are the
            // panel-width failure (runs 48316784640–48400735010). The
            // "side-panel" AX element is this ScrollView, not the outer
            // VStack: .accessibilityIdentifier is applied before
            // .accessibilityElement(children: .contain), so it attaches
            // to the first AX element in the subtree (the ScrollView),
            // and a container's AX frame is the union of its descendants.
            // The layout itself is correct — the VStack is 240pt at
            // screen x=572 (geo 750x381, insets 62/62/0/21, proven by
            // the tube solver) and the content ends at ~806 — but the
            // vertical scroll bar's AX frame is displaced to
            // (841,104,30,329), ~59pt right and 52pt down from the
            // viewport's true trailing edge, so the union read 302pt
            // (572..874) instead of 240pt. Every .frame(width: 240)
            // left the union untouched, because no frame binds a
            // descendant. Hiding the indicators removes the displaced
            // scroll-bar element (and its 3x7 indicator artifact at
            // (868,444)) from the AX subtree, so the frame becomes the
            // content union (~221-234pt, 25-27% of 874). Scrolling,
            // the identifier barrier, and all touch targets are
            // unchanged — the indicators are chrome, not content.
            .scrollIndicators(.hidden)
            .frame(width: 240)
        }
        .frame(width: 240)
        .background(parchment)
        .accessibilityIdentifier("side-panel")
        // A plain VStack is not an accessibility element on its own, so
        // the identifier above is invisible to XCTest without this: the
        // panel must exist as a container while its children stay exposed.
        .accessibilityElement(children: .contain)
    }

    // MARK: - Economy, level, streak, next unlock

    /// Two rows at 240pt: the currency chips, then the stars pill.
    /// One row no longer fits "Coins 0" + "Gems 0" + stars.
    private var economyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            CurrencyHUD(variant: .parchment, meta: meta)
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .foregroundColor(Color(hex: 0xFFD60A))
                    .font(.caption)
                Text("\(progress.totalStars)")
                    .font(.subheadline.bold())
                    .foregroundColor(ivoryText)
                    .accessibilityIdentifier("stars-balance")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(walnut)
            .clipShape(Capsule())
        }
    }

    /// Level, XP, streak, and next unlock in one card: the panel is only
    /// ~240pt tall in landscape, so the progress hook shares one card
    /// instead of three. All values are real MetaStore data: a level-up
    /// pays coins + one Magic Pour, +5 gems every 5th level.
    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "flask.fill")
                    .foregroundColor(Color(hex: 0xFF8A00))
                    .font(.caption)
                Text("Level \(meta.playerLevel)")
                    .font(.subheadline.bold())
                    .foregroundColor(darkText)
                    .accessibilityIdentifier("player-level")
                Spacer()
                Text("\(meta.xpIntoLevel) / \(meta.xpNeededForNextLevel) XP")
                    .font(.caption)
                    .foregroundColor(mutedText)
            }
            ProgressView(value: Double(meta.xpIntoLevel),
                         total: Double(meta.xpNeededForNextLevel))
                .tint(sage)
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                    .foregroundColor(Color(hex: 0xFF8A00))
                    .font(.caption)
                Text("Win streak \(meta.currentWinStreak)")
                    .font(.caption.bold())
                    .foregroundColor(darkText)
                Spacer()
                Text("Best \(meta.bestWinStreak)")
                    .font(.caption)
                    .foregroundColor(mutedText)
            }
            Text(nextUnlockText)
                .font(.caption)
                .foregroundColor(darkText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("next-unlock")
        }
        .padding(6)
        .background(parchmentDeep)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var nextUnlockText: String {
        let next = meta.playerLevel + 1
        var reward = "+\(MetaStore.levelUpCoinReward) coins, +1 Magic Pour"
        if next % MetaStore.levelUpGemEvery == 0 {
            reward += ", +\(MetaStore.levelUpGemReward) gems"
        }
        return "Next — Level \(next): \(reward)"
    }

    // MARK: - Boosters

    /// NOT lazy: a LazyVGrid virtualizes cells scrolled below the fold,
    /// and when the dead-end card shows the panel grows ~200pt, pushing
    /// the grid out of the accessibility tree entirely (run 48316784640:
    /// booster-undo/hint/shuffle/extraBottle/magicPour all missing while
    /// the banner was up). Six fixed cells, so a plain two-row stack
    /// costs nothing and the buttons always exist for VoiceOver/tests.
    private var boosterGrid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                panelBoosterButton(kind: .undo)
                panelBoosterButton(kind: .hint)
                panelBoosterButton(kind: .shuffle)
            }
            HStack(spacing: 6) {
                panelBoosterButton(kind: .extraBottle)
                panelBoosterButton(kind: .magicPour)
                shopCell
            }
        }
    }

    /// One stocked booster cell: icon, name, and a visible count badge —
    /// including 0, so the player always sees what they own. Tapping with
    /// stock uses the booster; tapping at 0 opens the shop (a real
    /// destination, never a dead control). Same disabled rules as the
    /// portrait panel had; the spend routing lives in GameView.
    private func panelBoosterButton(kind: BoosterKind) -> some View {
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
            onUseBooster(kind)
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    Image(systemName: kind.icon).font(.title3.bold())
                    Text(kind.name).font(.caption2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                .foregroundColor(ivoryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(walnut.opacity(disabled ? 0.35 : 1))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .opacity(disabled ? 0.55 : 1)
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

    private var shopCell: some View {
        Button {
            onOpenShop()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "bag.fill").font(.title3.bold())
                Text("Shop").font(.caption2.bold())
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(hex: 0xFF8A00).opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel("Booster Shop")
        .accessibilityIdentifier("booster-shop-button")
    }

    // MARK: - Quest slot (Package F fills this; container only)

    /// Clearly-marked empty quest-progress slot. No fake quest data, no
    /// fake progress — Package F builds the real quest board here.
    /// No container-level accessibility identifier/element: a container
    /// identifier swallows its children's identifiers (the dead-end
    /// banner proved it), so the slot exposes only `quest-slot-empty`.
    private var questSlot: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundColor(Color(hex: 0xFF8A00))
                    .font(.caption)
                Text("Recipe Quests")
                    .font(.subheadline.bold())
                    .foregroundColor(darkText)
            }
            Text("No quests yet — new recipes are on the way.")
                .font(.caption)
                .foregroundColor(mutedText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("quest-slot-empty")
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(darkText.opacity(0.35),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }

    // MARK: - Hint card

    private func hintCard(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb.fill")
                .foregroundColor(Color(hex: 0xFF8A00))
            Text(text)
                .font(.subheadline.bold())
                .foregroundColor(darkText)
                .accessibilityIdentifier("hint-text")
            Spacer()
            Button { engine.clearHint() } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundColor(mutedText)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss hint")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(parchmentDeep)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Dead-end card (MATCH 8)

    /// The dead-end state, in flow at the top of the panel: a real UI state
    /// with the three real outs — spare holder (stock, else coins), Undo,
    /// or a free Restart. Dismissible until the board changes again.
    /// It never covers the board: it is panel content, not an overlay.
    /// No container-level accessibility identifier or element: with
    /// `.accessibilityIdentifier` + `.accessibilityElement(children:
    /// .contain)` on the container, the title, subtitle, and all three
    /// outs surfaced under the container's identifier and
    /// `dead-end-title` / `dead-end-undo` etc. were unaddressable. A
    /// plain VStack leaves each child exposed under its own identifier.
    private var deadEndCard: some View {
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
            Button {
                onDeadEndExtraBottle()
            } label: {
                Text(deadEndBottleLabel)
                    .font(.caption.bold())
                    .foregroundColor(Color(hex: 0x2B1B4D))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color(hex: 0xFFD60A))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(engine.busy || engine.extraBottleActive
                      || (store.extraBottleCount == 0
                          && meta.coins < MetaStore.spareHolderRescueCoins))
            .accessibilityIdentifier("dead-end-extra-bottle")
            HStack(spacing: 8) {
                Button {
                    onDeadEndUndo()
                } label: {
                    Text("Undo (\(store.undoCount))")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.22))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(engine.busy || !engine.canUndo || store.undoCount == 0)
                .accessibilityIdentifier("dead-end-undo")
                Button {
                    onDeadEndRestart()
                } label: {
                    Text("Restart · Free")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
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
    }

    private var deadEndBottleLabel: String {
        if store.extraBottleCount > 0 {
            "Extra Bottle (\(store.extraBottleCount) owned)"
        } else {
            "Extra Bottle · \(MetaStore.spareHolderRescueCoins) coins"
        }
    }
}
