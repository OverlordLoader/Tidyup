import SwiftUI

/// Booster stock sheet. Purchases are disabled: this surface does NOT
/// transact — no coin packs, no ad grants, no purchase path of any
/// kind. It shows what the player owns and how boosters are earned by
/// playing (starter stock, level-ups, daily gifts, the wheel), with
/// the shop itself marked coming soon. Tapping a booster at 0 stock
/// lands here so the control is never dead and never a checkout.
struct BoosterShopView: View {
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var meta = MetaStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                CabinetBackground()
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Shop coming soon", systemImage: "hammer.fill")
                                .font(.headline)
                                .foregroundColor(CabinetTheme.honeyOak.ivoryTextColor)
                                .accessibilityIdentifier("shop-coming-soon")
                            Text("For now boosters are earned by playing: starter stock, apothecary level-ups, daily gifts, and the bonus wheel. Nothing here can be bought.")
                                .font(.subheadline)
                                .foregroundColor(CabinetTheme.honeyOak.ivoryTextColor.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                Image(systemName: "coins")
                                    .foregroundColor(Color(hex: 0xFFD60A))
                                Text("You have \(meta.coins) coins")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(meta.gems) gems")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.8))
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.white.opacity(0.08))
                    }
                    Section {
                        ForEach(BoosterKind.allCases, id: \.self) { kind in
                            boosterRow(kind)
                        }
                    } header: {
                        Text("Your boosters")
                            .foregroundColor(.white.opacity(0.6))
                    } footer: {
                        Text("Restart is always free, and no booster is ever required to finish a level.")
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Boosters")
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
        .tint(Color(hex: 0xFFD60A))
        .accessibilityIdentifier("booster-shop")
    }

    private func boosterRow(_ kind: BoosterKind) -> some View {
        HStack(spacing: 12) {
            Image(systemName: kind.icon)
                .font(.title2)
                .foregroundColor(Color(hex: 0xFFD60A))
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.name).font(.headline)
                Text(kind.detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text("Own \(store.count(for: kind))")
                .font(.subheadline.bold())
                .foregroundColor(.white.opacity(0.9))
                .accessibilityIdentifier("booster-stock-\(kind.rawValue)")
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.08))
    }
}
