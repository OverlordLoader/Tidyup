import SwiftUI

/// The collection screen: every cabinet restoration piece, restored
/// ones in brass and parchment, locked ones as dim silhouettes with
/// the levels still needed. Earned by completing levels only — there
/// is nothing to buy here and no currency involved.
struct CollectionView: View {
    @ObservedObject private var progress = ProgressStore.shared
    @Environment(\.dismiss) private var dismiss

    private var completed: Int {
        CabinetRestoration.completedLevels(
            stars: progress.stars, unlocked: progress.unlocked,
            totalLevels: LevelGenerator.totalLevels)
    }

    var body: some View {
        let theme = CabinetTheme.honeyOak
        let restored = CabinetRestoration.restoredPieces(completedLevels: completed)
        return NavigationStack {
            // CabinetBackground as the ScrollView's background, not
            // a ZStack sibling: its ignoresSafeArea expanded the
            // stack and pushed content under the nav bar (the old
            // magic .padding(.top, 36)) and behind the home
            // indicator (r3 review D7 + residual).
            ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(restored.count) of \(CabinetRestoration.pieces.count) pieces restored · \(completed) levels completed")
                                .font(.subheadline)
                                .foregroundColor(theme.ivoryTextColor.opacity(0.8))
                                .accessibilityIdentifier("collection-progress")
                            ProgressView(
                                value: Double(restored.count),
                                total: Double(CabinetRestoration.pieces.count))
                                .tint(theme.sageColor)
                            if let next = CabinetRestoration.nextPiece(completedLevels: completed) {
                                Text("Next: \(next.name) — complete \(next.requiredLevels - completed) more level\(next.requiredLevels - completed == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundColor(theme.ivoryTextColor.opacity(0.75))
                                    .accessibilityIdentifier("collection-next")
                            } else {
                                Text("The cabinet is fully restored.")
                                    .font(.caption)
                                    .foregroundColor(theme.ivoryTextColor.opacity(0.75))
                                    .accessibilityIdentifier("collection-next")
                            }
                        }
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(CabinetRestoration.pieces) { piece in
                                pieceCard(piece, restored: completed >= piece.requiredLevels)
                            }
                        }
                    }
                    .padding(16)
                    // Resting clearance, not just scrollable slack
                    // (r4 reviews: third card row clipped mid-word
                    // at rest behind the home indicator).
                    .padding(.bottom, 40)
                }
                .contentMargins(.bottom, 24, for: .scrollContent)
                .background(CabinetBackground())
            .navigationTitle("Cabinet Restoration")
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
        .accessibilityIdentifier("collection-screen")
    }

    private func pieceCard(_ piece: RestorationPiece, restored: Bool) -> some View {
        let theme = CabinetTheme.honeyOak
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: restored ? piece.icon : "lock.fill")
                    .font(.title3)
                    .foregroundColor(restored
                        ? theme.brassLightColor
                        : theme.ivoryTextColor.opacity(0.35))
                    .frame(width: 32, height: 32)
                    .background(theme.walnutColor.opacity(restored ? 1 : 0.45))
                    .clipShape(Circle())
                Text(piece.name)
                    .font(.subheadline.bold())
                    .foregroundColor(restored
                        ? theme.darkTextColor
                        : theme.darkTextColor.opacity(0.55))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if restored {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(theme.sageColor)
                }
            }
            Text(restored ? piece.detail
                          : "Complete \(piece.requiredLevels) levels to restore.")
                .font(.caption)
                .foregroundColor(theme.darkTextColor.opacity(restored ? 0.75 : 0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(theme.parchmentColor.opacity(restored ? 1 : 0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("collection-piece-\(piece.id)")
        .accessibilityLabel(restored
            ? "\(piece.name), restored. \(piece.detail)"
            : "\(piece.name), locked. Complete \(piece.requiredLevels) levels to restore.")
    }
}
