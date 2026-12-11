import SwiftUI

/// The landscape gameplay side panel (Package C): the continuous-play hook
/// visible DURING play — economy, streak, level/XP progress, next unlock,
/// and booster counts — plus the cabinet-restoration card.
/// The dead-end card and the hint card live here too, in flow, so they
/// never cover the board or the panel's other sections.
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
    var onRestart: () -> Void
    var onOpenCollection: () -> Void

    // Parchment treatment (CabinetTheme.honeyOak): the mock's parchment
    // panel with dark text. The dead-end card keeps its orange + white.
    private let parchment = CabinetTheme.honeyOak.parchmentColor
    private let parchmentDeep = CabinetTheme.honeyOak.parchmentDeepColor
    private let darkText = CabinetTheme.honeyOak.darkTextColor
    // 0.85, not 0.65: muted captions must clear WCAG AA 4.5:1
    // on parchmentDeep (r7 review: 2.65:1 at 0.65 on A9824F;
    // 4.61:1 at 0.85 on C09A63).
    private let mutedText = CabinetTheme.honeyOak.darkTextColor.opacity(0.85)
    /// Prose (next-unlock / next-piece lines) is expandable so
    /// the 168pt panel stays a glanceable HUD (r7 review:
    /// recompose, another recolor won't flip download appeal).
    @State private var showDetails = false
    private var panelWidth: CGFloat { BoardGeometry.sidePanelWidth }
    private let walnut = CabinetTheme.honeyOak.walnutColor
    private let ivoryText = CabinetTheme.honeyOak.ivoryTextColor
    private let sage = CabinetTheme.honeyOak.sageColor

    var body: some View {
        // The "side-panel" AX element is the parchment leaf below, NOT
        // the ScrollView and NOT this ZStack. Run 48408401086 proved
        // why: the ScrollView's own AX frame is (572,104,302,329) and
        // is INVARIANT to every layout change — .frame(width: panelWidth) at
        // every layer, sidePanelWidth 240->200, absolute .position(),
        // and hiding the scroll indicators (which did remove the scroll
        // bar + its 3x7 artifact from the tree: 44 descendants -> 42,
        // yet the frame stayed byte-identical). The scroll-bar theory
        // in the earlier comment was wrong. The frame reads like the
        // ScrollView's content frame (viewport + insets: 240+62 wide,
        // top 52+52), not its layout frame — the exact inset mechanism
        // is unproven, but the invariance is: no layout change moves
        // it. A leaf with no descendants cannot be inflated that way: its AX frame IS its layout frame (168pt,
        // 19.2% of 874), by construction. So the identifier lives on
        // the parchment leaf, the ScrollView is its sibling (never a
        // descendant of the identified element), and the ZStack itself
        // carries no identifier. The ScrollView stays: it is still the
        // scrolling container and its children keep their own
        // identifiers (they are not under any identified element now).
        ZStack(alignment: .topLeading) {
            // Parchment with a lit top edge and a wood frame, so the
            // panel sits IN the cabinet instead of pasted on it
            // (r2 review: flat cream slab, L* jump across a hard seam).
            LinearGradient(colors: [parchment, parchmentDeep],
                           startPoint: .top, endPoint: .bottom)
                .overlay(Rectangle().stroke(walnut.opacity(0.55), lineWidth: 3))
                .overlay(Rectangle().stroke(Color.white.opacity(0.35), lineWidth: 1)
                    .padding(2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("side-panel")
                .allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if engine.deadEnd && !deadEndDismissed {
                        deadEndCard
                    }
                    if let hintText = engine.hintText {
                        hintCard(hintText)
                    }
                    economyRow
                    progressCard
                    boosterGrid
                    restorationCard
                }
                // Content capped at panel width minus padding;
                // fixedSize(horizontal: false) keeps the VStack at
                // the proposed width (168pt panel, r6).
                .frame(width: panelWidth - 12)
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
            }
            // The ScrollView stays: it is the scrolling container for
            // the dead-end card + panel sections. Its own AX frame
            // reads (572,104,302,329) regardless of layout (run
            // 48408401086) — that is why the identifier must NOT sit
            // on it or above it. Hiding the indicators is kept: it
            // removed the scroll bar + its 3x7 artifact from the AX
            // tree (44 -> 42 descendants) and the bar is chrome, not
            // content. Scrolling and all touch targets are unchanged.
            .scrollIndicators(.hidden)
            .frame(width: panelWidth)
        }
        .frame(width: panelWidth)
        // Content never paints past the parchment backing (r2
        // review: restoration card extended below the cream).
        .clipped()
    }

    // MARK: - Economy, level, streak, next unlock

    /// Economy at 168pt: currency chips, stars pill below (the old rows (currency
    /// chips, then a stars pill) plus the progress card spent five
    /// economy readouts on screen during play. Coins + gems + stars now
    /// share a single row; identifiers and labels are unchanged, and
    /// the freed ~40pt pulls the restoration card up above the fold.
    private var economyRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            CurrencyHUD(variant: .parchment, compact: true, meta: meta)
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .foregroundColor(Color(hex: 0xFFD60A))
                    .font(.caption2)
                Text("\(progress.totalStars)")
                    .font(.caption.bold())
                    .foregroundColor(ivoryText)
                    .accessibilityIdentifier("stars-balance")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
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
                // "Apothecary Level" (the mock's label), never bare
                // "Level": the header's "Level 100" is the puzzle, this
                // is the player's apothecary rank — the two must not
                // read as the same number.
                Text("Apothecary Level \(meta.playerLevel)")
                    .font(.subheadline.bold())
                    .foregroundColor(darkText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("player-level")
            }
            Text("\(meta.xpIntoLevel) / \(meta.xpNeededForNextLevel) XP")
                .font(.caption2)
                .lineLimit(1)
                .foregroundColor(mutedText)
            ProgressView(value: Double(meta.xpIntoLevel),
                         total: Double(meta.xpNeededForNextLevel))
                .tint(sage)
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                    .foregroundColor(Color(hex: 0xFF8A00))
                    .font(.caption)
                Text("Win streak \(meta.currentWinStreak)")
                    .font(.caption.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundColor(darkText)
                Spacer()
                Text("Best \(meta.bestWinStreak)")
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundColor(mutedText)
            }
            if showDetails {
                Text(nextUnlockText)
                    .font(.caption)
                    .foregroundColor(darkText)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("next-unlock")
            }
            Button {
                showDetails.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(showDetails ? "Less" : "Details")
                        .font(.caption2.bold())
                    Image(systemName: showDetails
                          ? "chevron.up" : "chevron.down")
                        .font(.caption2.bold())
                }
                .foregroundColor(darkText)
                .frame(maxWidth: .infinity, minHeight: 22)
            }
            .accessibilityIdentifier("panel-details-toggle")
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
        return "Next — Apothecary Level \(next): \(reward)"
    }

    // MARK: - Boosters

    /// Mock composition: four large tool buttons in a 2x2 — Undo,
    /// Hint, + Bottle, Restart — with Shuffle and Magic Pour kept as
    /// a slim secondary row so no stocked booster loses its entry or
    /// its count badge. There is no Shop cell: purchases are disabled,
    /// and the booster sheet (HUD bag) is a non-transacting stock /
    /// coming-soon state. NOT lazy: a LazyVGrid virtualizes cells
    /// scrolled below the fold, and when the dead-end card shows the
    /// panel grows ~200pt, pushing the grid out of the accessibility
    /// tree entirely (run 48316784640). Fixed cells, plain stacks.
    private var boosterGrid: some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                panelBoosterButton(kind: .undo)
                panelBoosterButton(kind: .hint)
            }
            HStack(spacing: 5) {
                panelBoosterButton(kind: .extraBottle)
                restartCell
            }
            HStack(spacing: 5) {
                panelBoosterButton(kind: .shuffle, compact: true)
                panelBoosterButton(kind: .magicPour, compact: true)
            }
        }
    }

    /// Tool-button fill: warm walnut gradient (lit top edge) instead of
    /// flat brown, so the panel reads as polished wood at thumbnail
    /// size. Disabled state still dims via the cell opacity.
    private var toolButtonBackground: LinearGradient {
        LinearGradient(colors: [Color(hex: 0x7D5133), Color(hex: 0x54331F)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The mock's fourth tool: Restart, free as always (no hearts, no
    /// cost). Same action as the HUD restart.
    private var restartCell: some View {
        Button {
            onRestart()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "arrow.counterclockwise").font(.title3.bold())
                Text("Restart").font(.caption2.bold())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .foregroundColor(ivoryText)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(toolButtonBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Color(hex: 0xC8965D).opacity(0.45), lineWidth: 1))
            .opacity(engine.busy || engine.won || engine.shuffleCertifying ? 0.55 : 1)
        }
        .disabled(engine.busy || engine.won || engine.shuffleCertifying)
        .accessibilityLabel("Restart")
        .accessibilityHint("Start the level over. Free — no hearts, no cost.")
        .accessibilityIdentifier("panel-restart")
    }

    /// One stocked booster cell: icon, name, and a visible count badge —
    /// including 0, so the player always sees what they own. Tapping with
    /// stock uses the booster; tapping at 0 opens the booster sheet (a
    /// real, non-transacting destination, never a dead control). Same
    /// disabled rules as before; spend routing lives in GameView.
    /// `compact` cells (Shuffle / Magic Pour) sit in the secondary row.
    private func panelBoosterButton(kind: BoosterKind, compact: Bool = false) -> some View {
        let count = store.count(for: kind)
        let disabled: Bool = {
            // While a shuffle certifies off-main, panel cells are
            // disabled so no second spend races the pending debit.
            if engine.busy || engine.won || engine.shuffleCertifying { return true }
            switch kind {
            case .undo: return !engine.canUndo
            case .hint: return isSolved(engine.tubes) || engine.hintResolving
            case .shuffle: return isSolved(engine.tubes)
            case .extraBottle: return engine.extraBottleActive
            case .magicPour: return !engine.canMagicPour || engine.magicTapPending
            }
        }()
        // The mock labels the spare holder "+ Bottle"; the accessibility
        // label keeps the full booster name.
        let visibleName = kind == .extraBottle ? "+ Bottle" : kind.name
        return Button {
            onUseBooster(kind)
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    if (kind == .shuffle && engine.shuffleCertifying)
                        || (kind == .hint && engine.hintResolving)
                        || (kind == .magicPour && engine.magicTapPending) {
                        ProgressView()
                            .tint(ivoryText)
                            .frame(height: compact ? 20 : 28)
                    } else {
                        Image(systemName: kind.icon)
                            .font(compact ? .body.bold() : .title3.bold())
                    }
                    Text(visibleName).font(.caption2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                .foregroundColor(compact ? ivoryText.opacity(0.85) : ivoryText)
                .frame(maxWidth: .infinity, minHeight: compact ? 32 : 42)
                // Secondary row (Shuffle / Magic Pour) sits visually
                // below the 2x2: flatter, darker, thinner stroke
                // (r2 review).
                .background(compact
                    ? AnyShapeStyle(Color(hex: 0x54331F).opacity(0.75))
                    : AnyShapeStyle(toolButtonBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .stroke(Color(hex: 0xC8965D).opacity(compact ? 0.22 : 0.45),
                            lineWidth: 1))
                .opacity(disabled ? 0.55 : 1)
                // Small brass badge (r2 review): the 21pt saturated-
                // yellow dot was the loudest element in the frame
                // and read as an unread-notification marker. Offset
                // INWARD: +4 clipped right-column badges (Hint,
                // Magic Pour) at the panel's clipped trailing edge
                // (r3 review).
                Text("\(count)")
                    .font(.caption2.bold())
                    .foregroundColor(Color(hex: 0x2E2118))
                    .padding(3)
                    .background(count > 0 ? Color(hex: 0xF4D47C) : Color.white.opacity(0.45))
                    .clipShape(Circle())
                    .offset(x: -4, y: -4)
            }
        }
        .disabled(disabled)
        .accessibilityLabel(kind.name)
        .accessibilityValue("\(count) boosters")
        .accessibilityIdentifier("booster-\(kind.rawValue)")
    }

    // MARK: - Cabinet restoration card

    /// The panel surface the density decision preserved: restoration
    /// progress visible DURING play (the mock's Next-unlock card),
    /// tapping through to the collection. Earned by completing levels
    /// only. No container-level accessibility identifier/element: a
    /// container identifier swallows its children's identifiers, so
    /// the card exposes only its text/button hooks.
    private var restorationCard: some View {
        let completed = CabinetRestoration.completedLevels(
            stars: progress.stars, unlocked: progress.unlocked,
            totalLevels: LevelGenerator.totalLevels)
        let restored = CabinetRestoration.restoredPieces(completedLevels: completed)
        let next = CabinetRestoration.nextPiece(completedLevels: completed)
        return Button {
            onOpenCollection()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "archivebox.fill")
                        .foregroundColor(Color(hex: 0xFF8A00))
                        .font(.caption)
                    // Short label fits 168pt; accessibility
                    // label below keeps the full name.
                    Text("Restoration")
                        .font(.caption.bold())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(darkText)
                    Spacer()
                    Text("\(restored.count)/\(CabinetRestoration.pieces.count)")
                        .font(.caption.bold())
                        .foregroundColor(mutedText)
                }
                ProgressView(value: Double(restored.count),
                             total: Double(CabinetRestoration.pieces.count))
                    .tint(sage)
                if showDetails {
                    Text(next.map {
                        "Next: \($0.name) · \($0.requiredLevels - completed) level\($0.requiredLevels - completed == 1 ? "" : "s") to go"
                    } ?? "Fully restored.")
                        .font(.caption)
                        .foregroundColor(mutedText)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(parchmentDeep)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cabinet Restoration, \(restored.count) of \(CabinetRestoration.pieces.count) pieces restored. View collection.")
        .accessibilityIdentifier("restoration-card")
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
