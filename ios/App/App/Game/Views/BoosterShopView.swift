import SwiftUI

/// Booster Shop (MATCH 7): coin packs of 3/10 for every stocked booster,
/// bought with earned coins only (MetaStore Sink.boosterPack — no StoreKit,
/// no real money), plus one free per optional short video when out of stock.
/// Boosters are earned by playing too — starter stock, level-ups, daily
/// gifts, and the wheel — so the shop is never the only way to restock.
struct BoosterShopView: View {
    @ObservedObject private var store = StoreManager.shared
    @ObservedObject private var meta = MetaStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: 0x17102E).ignoresSafeArea()
                List {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "coins")
                                .foregroundColor(Color(hex: 0xFFD60A))
                            Text("You have \(meta.coins) coins")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(meta.gems) gems")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.8))
                        }
                        .listRowBackground(Color.white.opacity(0.08))
                    }
                    Section {
                        ForEach(BoosterKind.allCases, id: \.self) { kind in
                            boosterRow(kind)
                        }
                    } header: {
                        Text("Boosters — packs for earned coins")
                            .foregroundColor(.white.opacity(0.6))
                    } footer: {
                        Text("Boosters are earned by playing too: starter stock, level-ups, daily gifts, and the bonus wheel. A short video is never required — and never doubles stars, streaks, or chests.")
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Booster Shop")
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
            .alert("Booster Shop", isPresented: Binding(
                get: { notice != nil || store.lastError != nil },
                set: { if !$0 { notice = nil; store.lastError = nil } })) {
                Button("OK", role: .cancel) { notice = nil; store.lastError = nil }
            } message: {
                Text(notice ?? store.lastError ?? "")
            }
        }
        .tint(Color(hex: 0xFFD60A))
        .accessibilityIdentifier("booster-shop")
    }

    private func boosterRow(_ kind: BoosterKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
            }
            HStack(spacing: 8) {
                buyButton(kind: kind, count: BoosterKind.pack3Count,
                          price: BoosterKind.pack3Price)
                buyButton(kind: kind, count: BoosterKind.pack10Count,
                          price: BoosterKind.pack10Price)
                if store.count(for: kind) == 0 {
                    Button("Free · Watch ad") {
                        SoundManager.shared.play(.click)
                        AdsManager.shared.showRewarded { earned in
                            if earned {
                                _ = store.grantBooster(kind)
                            } else {
                                store.lastError = "No reward was earned. The ad may be unavailable; you can keep playing and try again later."
                            }
                        }
                    }
                    .buttonStyle(ShopButtonStyle())
                    .accessibilityIdentifier("ad-\(kind.rawValue)")
                }
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.08))
    }

    private func buyButton(kind: BoosterKind, count: Int, price: Int) -> some View {
        Button("\(count) · \(price) coins") {
            SoundManager.shared.play(.click)
            Haptics.tap()
            buy(kind: kind, count: count, price: price)
        }
        .buttonStyle(ShopButtonStyle())
        .disabled(meta.coins < price)
        .accessibilityIdentifier("buy-\(kind.rawValue)-\(count)")
    }

    /// Grant first, then spend: if the spend cannot be recorded (it was
    /// pre-checked affordable, so this is near-impossible), the grant is
    /// rolled back one booster at a time and no coins move.
    private func buy(kind: BoosterKind, count: Int, price: Int) {
        guard meta.coins >= price else { return }
        guard store.grantBooster(kind, count: count) else {
            notice = "Your boosters could not be saved. No coins were spent."
            return
        }
        guard meta.spendCoins(price, sink: .boosterPack) else {
            for _ in 0..<count { _ = store.consumeBooster(kind) }
            notice = "The purchase could not be completed. No coins were spent."
            return
        }
    }
}

private struct ShopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .foregroundColor(Color(hex: 0x2B1B4D))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(hex: 0xFFD60A))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
