import Foundation
import Combine

/// One day's gift on the 7-day track (MATCH 4). Day 7 is the chest bundle:
/// coins + gems + boosters, shown as opened — the chest system itself lands
/// in Package E, so no chest button ships here that does nothing.
struct DailyGift: Equatable {
    let day: Int          // 1...7
    let coins: Int
    let gems: Int
    let boosters: Int     // Magic Pour boosters

    var label: String {
        var parts: [String] = []
        if coins > 0 { parts.append("+\(coins) coins") }
        if gems > 0 { parts.append("+\(gems) gems") }
        if boosters > 0 { parts.append("+\(boosters) Magic Pour\(boosters > 1 ? "s" : "")") }
        return parts.joined(separator: ", ")
    }
}

/// One segment of the Daily Bonus Wheel (MATCH 5). Every segment pays coins,
/// so a spin always lands a visible coin reward; some segments add gems or
/// a Magic Pour booster on top.
struct WheelPrize: Equatable {
    let coins: Int
    let gems: Int
    let boosters: Int

    var label: String {
        var text = "+\(coins) coins"
        if gems > 0 { text += "  +\(gems) gems" }
        if boosters > 0 { text += "  +\(boosters) Magic Pour" }
        return text
    }
}

/// Package B daily layer (MATCH 3, 4, 5): Daily Challenge, daily gift,
/// bonus wheel. All state is local, offline, no sign-in. A missed day costs
/// nothing: the gift run waits for you (Devikon model) and the daily streak
/// only counts consecutive days you actually completed the daily board.
final class DailyStore: ObservableObject {
    static let shared = DailyStore()

    // MARK: - UTC day math (single source of truth)

    /// Whole UTC days since 1970-01-01. All daily state keys off this, so
    /// the daily board, gift, and wheel all flip at the same UTC midnight.
    static func dayNumber(for date: Date = Date()) -> Int {
        Int(floor(date.timeIntervalSince1970 / 86400))
    }

    /// "2026-12-08" style label for the UTC date (used for the share text
    /// and the daily board title).
    static func dayLabel(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Public seed for the day's board: same seed for everyone, every device.
    /// dayNumber * golden-ratio constant + fixed salt; the xorshift generator
    /// in LevelGenerator does the rest. Pinned values (re-derived from this
    /// formula): 2026-12-08 (day 20795) -> 309832514313062613;
    /// 2026-12-09 (day 20796) -> 11710547333636261098.
    static func seed(for date: Date = Date()) -> UInt64 {
        UInt64(dayNumber(for: date)) &* 0x9E3779B97F4A7C15 &+ 0xD411_CAFE
    }

    /// Today's board: 4 colors, 2 empty tubes, certified solvable by the
    /// same inverse-replay certification as the ladder levels.
    func todayDef() -> LevelDef {
        LevelGenerator.generateDaily(seed: Self.seed())
    }

    // MARK: - Daily Challenge streak (own counter — NOT MetaStore.dailyStreak,
    // which counts days with a level win)

    @Published private(set) var dailyStreak: Int
    @Published private(set) var bestDailyStreak: Int
    /// UTC day number of the last completed daily, if any.
    @Published private(set) var lastCompletedDay: Int?
    @Published private(set) var lastDailyStars: Int
    @Published private(set) var lastDailyMoves: Int

    // MARK: - Daily gift (7-day cycle, forgiving miss rule)

    /// Position in the cycle, 1...7. Advances only when a gift is claimed;
    /// a missed day never resets it — the run waits for you.
    @Published private(set) var giftDay: Int
    @Published private(set) var lastGiftDay: Int?

    // MARK: - Bonus wheel

    @Published private(set) var lastWheelDay: Int?

    private let defaults: UserDefaults

    private enum Keys {
        static let dailyStreak = "tidyup.daily.streak"
        static let bestDailyStreak = "tidyup.daily.bestStreak"
        static let lastCompletedDay = "tidyup.daily.lastCompletedDay"
        static let lastDailyStars = "tidyup.daily.lastStars"
        static let lastDailyMoves = "tidyup.daily.lastMoves"
        static let giftDay = "tidyup.daily.giftDay"
        static let lastGiftDay = "tidyup.daily.lastGiftDay"
        static let lastWheelDay = "tidyup.daily.lastWheelDay"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.dailyStreak = max(0, defaults.integer(forKey: Keys.dailyStreak))
        self.bestDailyStreak = max(0, defaults.integer(forKey: Keys.bestDailyStreak))
        let completed = defaults.integer(forKey: Keys.lastCompletedDay)
        self.lastCompletedDay = completed > 0 ? completed : nil
        self.lastDailyStars = max(0, defaults.integer(forKey: Keys.lastDailyStars))
        self.lastDailyMoves = max(0, defaults.integer(forKey: Keys.lastDailyMoves))
        let gift = defaults.integer(forKey: Keys.giftDay)
        self.giftDay = (1...7).contains(gift) ? gift : 1
        let lastGift = defaults.integer(forKey: Keys.lastGiftDay)
        self.lastGiftDay = lastGift > 0 ? lastGift : nil
        let lastWheel = defaults.integer(forKey: Keys.lastWheelDay)
        self.lastWheelDay = lastWheel > 0 ? lastWheel : nil
    }

    // MARK: - Daily Challenge

    var hasCompletedToday: Bool { lastCompletedDay == Self.dayNumber() }
    var hasCompletedTodayStars: Int { hasCompletedToday ? lastDailyStars : 0 }

    /// Records a daily win. Returns false when today is already completed
    /// (replays pay nothing and never extend the streak). The streak counts
    /// consecutive completed days: yesterday -> +1, any earlier gap -> 1.
    @discardableResult
    func recordCompletion(stars: Int, moves: Int) -> Bool {
        let today = Self.dayNumber()
        guard lastCompletedDay != today else { return false }
        if lastCompletedDay == today - 1 {
            dailyStreak += 1
        } else {
            dailyStreak = 1
        }
        bestDailyStreak = max(bestDailyStreak, dailyStreak)
        lastCompletedDay = today
        lastDailyStars = stars
        lastDailyMoves = moves
        save()
        objectWillChange.send()
        return true
    }

    // MARK: - Daily gift tables (single source of truth)

    /// Day 1..7. Day 7 is the chest bundle (150 coins + 5 gems + 2 boosters).
    static func gift(forDay day: Int) -> DailyGift {
        switch day {
        case 1: return DailyGift(day: 1, coins: 30, gems: 0, boosters: 0)
        case 2: return DailyGift(day: 2, coins: 50, gems: 0, boosters: 0)
        case 3: return DailyGift(day: 3, coins: 20, gems: 0, boosters: 1)
        case 4: return DailyGift(day: 4, coins: 75, gems: 0, boosters: 0)
        case 5: return DailyGift(day: 5, coins: 0, gems: 3, boosters: 0)
        case 6: return DailyGift(day: 6, coins: 50, gems: 0, boosters: 1)
        default: return DailyGift(day: 7, coins: 150, gems: 5, boosters: 2)
        }
    }

    var todaysGift: DailyGift { Self.gift(forDay: giftDay) }
    var hasClaimedGiftToday: Bool { lastGiftDay == Self.dayNumber() }

    /// Claims today's gift. Returns nil when already claimed today. The
    /// caller pays the reward (MetaStore / StoreManager); this only advances
    /// the cycle: day 7 wraps back to day 1.
    func claimGift() -> DailyGift? {
        guard !hasClaimedGiftToday else { return nil }
        let gift = todaysGift
        lastGiftDay = Self.dayNumber()
        giftDay = giftDay == 7 ? 1 : giftDay + 1
        save()
        objectWillChange.send()
        return gift
    }

    // MARK: - Bonus wheel tables (single source of truth)

    /// 8 segments. Higher daily streak shifts the whole table up:
    /// streak 0–1 -> tier 0, 2–3 -> tier 1, 4+ -> tier 2.
    /// Tier 0 coin values: {20, 25, 30, 35, 40, 45, 50}.
    /// Tier 1 coin values: {40, 50, 60, 70, 75, 80, 90}.
    /// Tier 2 coin values: {75, 90, 100, 110, 120, 130, 150}.
    static func wheelPrizes(streak: Int) -> [WheelPrize] {
        if streak >= 4 {
            return [
                WheelPrize(coins: 75, gems: 0, boosters: 0),
                WheelPrize(coins: 100, gems: 0, boosters: 0),
                WheelPrize(coins: 90, gems: 0, boosters: 0),
                WheelPrize(coins: 120, gems: 0, boosters: 0),
                WheelPrize(coins: 110, gems: 0, boosters: 0),
                WheelPrize(coins: 150, gems: 0, boosters: 0),
                WheelPrize(coins: 100, gems: 2, boosters: 0),
                WheelPrize(coins: 130, gems: 0, boosters: 2),
            ]
        } else if streak >= 2 {
            return [
                WheelPrize(coins: 40, gems: 0, boosters: 0),
                WheelPrize(coins: 50, gems: 0, boosters: 0),
                WheelPrize(coins: 60, gems: 0, boosters: 0),
                WheelPrize(coins: 70, gems: 0, boosters: 0),
                WheelPrize(coins: 80, gems: 0, boosters: 0),
                WheelPrize(coins: 60, gems: 1, boosters: 0),
                WheelPrize(coins: 75, gems: 0, boosters: 1),
                WheelPrize(coins: 90, gems: 0, boosters: 1),
            ]
        } else {
            return [
                WheelPrize(coins: 20, gems: 0, boosters: 0),
                WheelPrize(coins: 30, gems: 0, boosters: 0),
                WheelPrize(coins: 25, gems: 0, boosters: 0),
                WheelPrize(coins: 40, gems: 0, boosters: 0),
                WheelPrize(coins: 35, gems: 0, boosters: 0),
                WheelPrize(coins: 50, gems: 0, boosters: 0),
                WheelPrize(coins: 30, gems: 1, boosters: 0),
                WheelPrize(coins: 45, gems: 0, boosters: 1),
            ]
        }
    }

    var todaysWheelPrizes: [WheelPrize] { Self.wheelPrizes(streak: dailyStreak) }
    var hasSpunWheelToday: Bool { lastWheelDay == Self.dayNumber() }

    /// Records a wheel spin. Returns false when already spun today. The
    /// caller pays the prize; this only marks the day as spun.
    @discardableResult
    func recordWheelSpin() -> Bool {
        guard !hasSpunWheelToday else { return false }
        lastWheelDay = Self.dayNumber()
        save()
        objectWillChange.send()
        return true
    }

    private func save() {
        defaults.set(dailyStreak, forKey: Keys.dailyStreak)
        defaults.set(bestDailyStreak, forKey: Keys.bestDailyStreak)
        defaults.set(lastDailyStars, forKey: Keys.lastDailyStars)
        defaults.set(lastDailyMoves, forKey: Keys.lastDailyMoves)
        defaults.set(giftDay, forKey: Keys.giftDay)
        if let lastCompletedDay { defaults.set(lastCompletedDay, forKey: Keys.lastCompletedDay) }
        if let lastGiftDay { defaults.set(lastGiftDay, forKey: Keys.lastGiftDay) }
        if let lastWheelDay { defaults.set(lastWheelDay, forKey: Keys.lastWheelDay) }
    }
}
