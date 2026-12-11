import SwiftUI

// MARK: - Daily Gift (MATCH 4)

/// 7-day gift track. The run waits for you: a missed day never resets the
/// cycle, and a gift is claimable once per calendar day (UTC). Day 7 pays
/// the chest bundle (coins + gems + boosters), shown as opened — the chest
/// system itself lands in Package E, so no chest button ships here.
struct DailyGiftView: View {
    @ObservedObject private var daily = DailyStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var store = StoreManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var claimed: DailyGift?

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: 0x17102E).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        Text("Come back every day — the run waits for you, a missed day never resets it.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        // Landscape (Package C-L): ONE ROW of all 7 gift
                        // cells across the wide sheet — same cells, same
                        // claim flow, only the arrangement changed.
                        HStack(spacing: 10) {
                            ForEach(1...7, id: \.self) { day in
                                giftCell(day: day)
                            }
                        }
                        if let claimed {
                            VStack(spacing: 6) {
                                Text("Gift claimed!")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Text(claimed.label)
                                    .font(.subheadline.bold())
                                    .foregroundColor(Color(hex: 0xFFD60A))
                                    .accessibilityIdentifier("gift-claimed")
                                if claimed.day == 7 {
                                    Text("Chest bundle opened: your day-7 reward is in your balance now.")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.7))
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .padding(14)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        } else if daily.hasClaimedGiftToday {
                            Text("Already claimed today — come back tomorrow for Day \(daily.giftDay).")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.75))
                                .multilineTextAlignment(.center)
                                .accessibilityIdentifier("gift-claimed")
                        } else {
                            Button {
                                claim()
                            } label: {
                                Text("Claim Day \(daily.giftDay) gift: \(daily.todaysGift.label)")
                                    .font(.headline)
                                    .foregroundColor(Color(hex: 0x2B1B4D))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color(hex: 0xFFD60A))
                                    .clipShape(RoundedRectangle(cornerRadius: 20))
                            }
                            .accessibilityIdentifier("claim-gift")
                            .accessibilityLabel("Claim Day \(daily.giftDay) gift")
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Daily Gift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(Color(hex: 0xFFD60A))
                }
            }
        }
        .tint(Color(hex: 0xFFD60A))
    }

    private func giftCell(day: Int) -> some View {
        let gift = DailyStore.gift(forDay: day)
        let isCurrent = day == daily.giftDay && !daily.hasClaimedGiftToday
        let isPastCycle = day < daily.giftDay
        return VStack(spacing: 4) {
            Image(systemName: day == 7 ? "gift.fill" : "circle.fill")
                .font(.title2)
                .foregroundColor(day == 7 ? Color(hex: 0xFF8A00) : .yellow)
            Text("Day \(day)")
                .font(.caption.bold())
                .foregroundColor(.white)
            Text(gift.label)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .padding(8)
        .background(isCurrent ? Color(hex: 0xFFD60A).opacity(0.25)
                    : Color.white.opacity(isPastCycle ? 0.06 : 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isCurrent ? Color(hex: 0xFFD60A) : Color.clear, lineWidth: 2)
        )
        // .combine BEFORE .accessibilityIdentifier: with the identifier
        // first, it propagates to the identifierless children (image,
        // "Day 1", "+30 coins"), each surfacing as a separate match for
        // container("gift-day-N") — and .combine then only adds a parent
        // whose identifier is the children's concatenated (run
        // 48338866484). Combined first, the cell is one element and the
        // identifier lands on that element alone.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gift-day-\(day)")
        .accessibilityLabel("Day \(day) gift, \(gift.label)")
    }

    private func claim() {
        guard let gift = daily.claimGift() else { return }
        if gift.coins > 0 { meta.earnCoins(gift.coins, source: .daily) }
        if gift.gems > 0 { meta.earnGems(gift.gems, source: .daily) }
        for _ in 0..<gift.boosters { _ = store.grantEarnedBooster() }
        claimed = gift
        SoundManager.shared.play(.click)
        Haptics.tap()
    }
}

// MARK: - Daily Bonus Wheel (MATCH 5)

/// A real working wheel: 8 visible segments, animated spin, result shown.
/// One spin per calendar day (UTC). A higher daily streak shifts the whole
/// prize table up (see DailyStore.wheelPrizes).
struct DailyWheelView: View {
    @ObservedObject private var daily = DailyStore.shared
    @ObservedObject private var meta = MetaStore.shared
    @ObservedObject private var store = StoreManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation: Double = 0
    @State private var spinning = false
    @State private var landedPrize: WheelPrize?
    @State private var landedIndex: Int?

    private var prizes: [WheelPrize] { daily.todaysWheelPrizes }
    private let segmentColors: [Color] = [
        Color(hex: 0xFF6B6B), Color(hex: 0xFFD60A), Color(hex: 0x4ADE80), Color(hex: 0x38BDF8),
        Color(hex: 0xC084FC), Color(hex: 0xFB923C), Color(hex: 0x2DD4BF), Color(hex: 0xF472B6),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: 0x17102E).ignoresSafeArea()
                ScrollView {
                    // Landscape (Package C-L): TWO COLUMNS — the wheel
                    // (320pt) on the left, streak text, result/spun text,
                    // and the Spin button in the right column. The spin
                    // math, prize table, and recordWheelSpin flow are
                    // untouched; only the arrangement changed.
                    HStack(alignment: .top, spacing: 24) {
                        ZStack(alignment: .top) {
                            wheel
                                .rotationEffect(.degrees(rotation))
                            Image(systemName: "triangle.fill")
                                .font(.title2)
                                .foregroundColor(Color(hex: 0xFFD60A))
                                .offset(y: -6)
                        }
                        .padding(.top, 12)
                        .frame(width: 320)
                        // .ignore (not .combine): the wheel's GeometryReader
                        // breaks .combine — neither the GeometryReader, the
                        // inner ZStack, nor this outer ZStack produced an
                        // element with .combine + identifier (runs
                        // 48344231396–48363115643). With .ignore the
                        // children are hidden from the AX tree and this
                        // ZStack is a single element with the identifier.
                        // The Spin button is a sibling (right column), so
                        // it is unaffected.
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("bonus-wheel")
                        .accessibilityLabel("Bonus wheel, 8 prizes")
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Daily streak \(daily.dailyStreak) — higher streaks spin for bigger prizes.")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.75))
                            if let landedPrize {
                                VStack(spacing: 4) {
                                    Text("You won!")
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Text(landedPrize.label)
                                        .font(.title3.bold())
                                        .foregroundColor(Color(hex: 0xFFD60A))
                                        .accessibilityIdentifier("wheel-result")
                                }
                                .padding(14)
                                .background(Color.white.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            } else if daily.hasSpunWheelToday {
                                Text("Already spun today — come back tomorrow for another spin.")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.75))
                                    .multilineTextAlignment(.center)
                                    .accessibilityIdentifier("wheel-spun-today")
                            }
                            Button {
                                spin()
                            } label: {
                                Text(spinning ? "Spinning…" : "Spin the Wheel")
                                    .font(.headline)
                                    .foregroundColor(Color(hex: 0x2B1B4D))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color(hex: 0xFFD60A))
                                    .clipShape(RoundedRectangle(cornerRadius: 20))
                            }
                            .disabled(spinning || daily.hasSpunWheelToday)
                            .opacity(spinning || daily.hasSpunWheelToday ? 0.45 : 1)
                            .accessibilityIdentifier("spin-wheel")
                            .accessibilityLabel("Spin the Wheel")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding()
                }
            }
            .navigationTitle("Bonus Wheel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(Color(hex: 0xFFD60A))
                }
            }
        }
        .tint(Color(hex: 0xFFD60A))
    }

    private var wheel: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, 320)
            let centre = CGPoint(x: geo.size.width / 2, y: size / 2)
            ZStack {
                ForEach(0..<8, id: \.self) { i in
                    Wedge(startDegrees: Double(i) * 45 - 90, endDegrees: Double(i + 1) * 45 - 90)
                        .fill(segmentColors[i % segmentColors.count])
                }
                ForEach(0..<8, id: \.self) { i in
                    let angle = Angle(degrees: Double(i) * 45 + 22.5 - 90)
                    let radius = size * 0.32
                    VStack(spacing: 0) {
                        Text("\(prizes[i].coins)")
                            .font(.headline.bold())
                        Text(prizeSuffix(i))
                            .font(.caption2.bold())
                    }
                    .foregroundColor(Color(hex: 0x2B1B4D))
                    .position(x: centre.x + radius * CGFloat(cos(angle.radians)),
                              y: centre.y + radius * CGFloat(sin(angle.radians)))
                }
                Circle()
                    .fill(Color(hex: 0x2B1B4D))
                    .frame(width: 64, height: 64)
                    .overlay(
                        Image(systemName: "star.fill")
                            .foregroundColor(Color(hex: 0xFFD60A))
                            .font(.title2)
                    )
                    // The wheel container itself never surfaces as an AX
                    // element (GeometryReader + .combine/.ignore all
                    // failed, runs 48344231396–48378712115), so the hub
                    // is the wheel's addressable proxy for the test: it
                    // sits at the wheel's centre, so "Spin is right of
                    // the hub" still proves the two-column layout.
                    .accessibilityIdentifier("bonus-wheel-hub")
            }
            // (No accessibility modifiers here: they live on the outer
            // ZStack in body — a GeometryReader is transparent to the AX
            // tree, and .combine + identifier on the inner ZStack
            // produced no element either. See body.)
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: size / 2)
        }
        .frame(height: 320)
    }

    private func prizeSuffix(_ i: Int) -> String {
        let prize = prizes[i]
        if prize.gems > 0 { return "+\(prize.gems) gems" }
        if prize.boosters > 0 { return "+Magic Pour" }
        return "coins"
    }

    private func spin() {
        guard !spinning, daily.recordWheelSpin() else { return }
        spinning = true
        let index = Int.random(in: 0..<8)
        landedIndex = index
        let prize = prizes[index]
        // Segment i is centred at i*45 + 22.5 degrees from the top (-90).
        // Rotate so that centre lands under the pointer at the top (270° in
        // SwiftUI's angle space, where 0° is east and angles run clockwise).
        let centre = Double(index) * 45 + 22.5 - 90
        let needed = 270 - centre
        let target = rotation + 1800 + ((needed.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360))
        let award = {
            if prize.coins > 0 { meta.earnCoins(prize.coins, source: .daily) }
            if prize.gems > 0 { meta.earnGems(prize.gems, source: .daily) }
            for _ in 0..<prize.boosters { _ = store.grantEarnedBooster() }
            landedPrize = prize
            spinning = false
            SoundManager.shared.play(.click)
            Haptics.tap()
        }
        if reduceMotion {
            rotation = target
            award()
        } else {
            withAnimation(.easeOut(duration: 2.5)) { rotation = target }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: award)
        }
    }
}

/// One 45-degree pie slice of the wheel, drawn from the centre.
struct Wedge: Shape {
    let startDegrees: Double
    let endDegrees: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: centre)
        path.addArc(center: centre, radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(startDegrees), endAngle: .degrees(endDegrees),
                    clockwise: false)
        path.closeSubpath()
        return path
    }
}
