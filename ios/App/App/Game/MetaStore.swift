import Foundation
import Combine

/// Persistent coins/gems economy, player level/XP, and streaks (MATCH 9 + 16).
/// Earned only by playing — no purchases, no StoreKit changes, works offline.
///
/// Earn sources that exist NOW: level wins and win streaks. Later packages
/// add daily gifts, chests, and milestones through `earnCoins` / `earnGems`
/// with a `Source`; sinks (bottle styles, booster packs, spare holder) go
/// through `spendCoins` / `spendGems` with a `Sink`. No rework of this store
/// is needed for either.
final class MetaStore: ObservableObject {
    static let shared = MetaStore()

    // MARK: - Economy tables (single source of truth)

    /// Where a reward came from. Cases for later packages are declared now
    /// so their sources plug in without touching this store.
    enum Source: String {
        case win, streakBonus, levelUp, daily, chest, milestone, quest
    }

    /// What coins/gems are spent on. Sinks land in later packages.
    enum Sink: String {
        case bottleStyle, boosterPack, spareHolder
    }

    /// Coins for winning a level: full pay the first time, small pay on replay.
    static let firstWinCoins = 20
    static let replayWinCoins = 5
    /// Consecutive-win bonus: +5 coins per win in the streak, capped at +25.
    static let streakBonusPerWin = 5
    static let streakBonusCap = 25
    /// Level-up pays coins + one Magic Pour booster; every 5th level-up
    /// also pays gems.
    static let levelUpCoinReward = 50
    static let levelUpGemReward = 5
    static let levelUpGemEvery = 5
    /// Coins for a spare-holder rescue from the dead-end banner (MATCH 8):
    /// the out when the player is out of Extra Bottle stock. Paid through
    /// Sink.spareHolder — earned coins only, never a purchase.
    static let spareHolderRescueCoins = 40

    /// XP for a first win. Hard/boss levels (Package D) pay more; the table
    /// already accepts them so no rework is needed when they arrive.
    static func xpForFirstWin(isHard: Bool = false, isBoss: Bool = false) -> Int {
        if isBoss { return 200 }
        if isHard { return 150 }
        return 100
    }

    /// XP needed to go from `level` to `level + 1`: 100, 200, 300, ...
    static func xpNeeded(forLevel level: Int) -> Int { 100 * max(1, level) }

    /// Player level derived from total XP. Level 1 at 0 XP; reaching
    /// level 2 takes 100 XP, level 3 takes 300 total, level 4 takes 600.
    static func level(forTotalXP xp: Int) -> Int {
        var level = 1
        var remaining = max(0, xp)
        while remaining >= xpNeeded(forLevel: level) {
            remaining -= xpNeeded(forLevel: level)
            level += 1
        }
        return level
    }

    /// XP earned inside the current level (0 ..< xpNeeded(forLevel:)).
    static func xpIntoLevel(forTotalXP xp: Int) -> Int {
        var level = 1
        var remaining = max(0, xp)
        while remaining >= xpNeeded(forLevel: level) {
            remaining -= xpNeeded(forLevel: level)
            level += 1
        }
        return remaining
    }

    // MARK: - State

    @Published private(set) var coins: Int
    @Published private(set) var gems: Int
    @Published private(set) var totalXP: Int
    @Published private(set) var currentWinStreak: Int
    @Published private(set) var bestWinStreak: Int
    /// Consecutive calendar days with at least one level win.
    @Published private(set) var dailyStreak: Int
    /// Chests opened. The chest system lands in Package E; the counter is
    /// here now so the stats page shows a real (zero) number, not a placeholder.
    @Published private(set) var chestsOpened: Int

    private var lastWinDay: Date?
    private let defaults: UserDefaults

    var playerLevel: Int { Self.level(forTotalXP: totalXP) }
    var xpIntoLevel: Int { Self.xpIntoLevel(forTotalXP: totalXP) }
    var xpNeededForNextLevel: Int { Self.xpNeeded(forLevel: playerLevel) }

    private enum Keys {
        static let coins = "tidyup.meta.coins"
        static let gems = "tidyup.meta.gems"
        static let totalXP = "tidyup.meta.totalXP"
        static let winStreak = "tidyup.meta.winStreak"
        static let bestWinStreak = "tidyup.meta.bestWinStreak"
        static let dailyStreak = "tidyup.meta.dailyStreak"
        static let lastWinDay = "tidyup.meta.lastWinDay"
        static let chestsOpened = "tidyup.meta.chestsOpened"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.coins = max(0, defaults.integer(forKey: Keys.coins))
        self.gems = max(0, defaults.integer(forKey: Keys.gems))
        self.totalXP = max(0, defaults.integer(forKey: Keys.totalXP))
        self.currentWinStreak = max(0, defaults.integer(forKey: Keys.winStreak))
        self.bestWinStreak = max(0, defaults.integer(forKey: Keys.bestWinStreak))
        self.dailyStreak = max(0, defaults.integer(forKey: Keys.dailyStreak))
        self.chestsOpened = max(0, defaults.integer(forKey: Keys.chestsOpened))
        let interval = defaults.double(forKey: Keys.lastWinDay)
        self.lastWinDay = interval > 0 ? Date(timeIntervalSince1970: interval) : nil
    }

    // MARK: - Earning and spending

    func earnCoins(_ amount: Int, source: Source) {
        guard amount > 0 else { return }
        coins += amount
        save()
        objectWillChange.send()
    }

    func earnGems(_ amount: Int, source: Source) {
        guard amount > 0 else { return }
        gems += amount
        save()
        objectWillChange.send()
    }

    /// Spends coins only if the balance covers it. Returns false without
    /// changing anything when the player cannot afford it.
    @discardableResult
    func spendCoins(_ amount: Int, sink: Sink) -> Bool {
        guard amount > 0, coins >= amount else { return false }
        coins -= amount
        save()
        objectWillChange.send()
        return true
    }

    @discardableResult
    func spendGems(_ amount: Int, sink: Sink) -> Bool {
        guard amount > 0, gems >= amount else { return false }
        gems -= amount
        save()
        objectWillChange.send()
        return true
    }

    /// A chest was opened (Package E). The counter lives here so the stats
    /// page is real from day one.
    func noteChestOpened() {
        chestsOpened += 1
        save()
        objectWillChange.send()
    }

    // MARK: - Winning

    /// The full reward for winning a level. Call exactly once per win.
    @discardableResult
    func recordWin(levelIndex: Int, isFirstWin: Bool, stars: Int,
                   isHard: Bool = false, isBoss: Bool = false) -> WinReward {
        let baseCoins = isFirstWin ? Self.firstWinCoins : Self.replayWinCoins
        currentWinStreak += 1
        bestWinStreak = max(bestWinStreak, currentWinStreak)
        let streakBonus = min(Self.streakBonusPerWin * currentWinStreak, Self.streakBonusCap)
        let xp = isFirstWin ? Self.xpForFirstWin(isHard: isHard, isBoss: isBoss) : 0
        let oldLevel = playerLevel
        totalXP += xp
        let newLevel = playerLevel
        let leveledUp = newLevel > oldLevel
        let levelUpCoins = leveledUp ? Self.levelUpCoinReward : 0
        let gemsEarned = (leveledUp && newLevel % Self.levelUpGemEvery == 0)
            ? Self.levelUpGemReward : 0
        let totalCoins = baseCoins + streakBonus + levelUpCoins
        coins += totalCoins
        gems += gemsEarned
        noteWinDay()
        save()
        objectWillChange.send()
        return WinReward(baseCoins: baseCoins, streakBonus: streakBonus, xp: xp,
                         leveledUp: leveledUp, newLevel: newLevel,
                         levelUpCoins: levelUpCoins, gems: gemsEarned,
                         boosterDue: leveledUp)
    }

    /// The reward for winning the Daily Challenge (MATCH 3). Paid exactly
    /// once per day — DailyStore.recordCompletion guards the repeat. The
    /// daily win pays 30 coins + 50 XP; a level-up pays the same bonus as a
    /// ladder level-up (50 coins + 1 Magic Pour, +5 gems every 5th level).
    /// A daily win does NOT touch the win streak or the ladder daily streak.
    @discardableResult
    func recordDailyWin() -> WinReward {
        let xp = 50
        let oldLevel = playerLevel
        totalXP += xp
        let newLevel = playerLevel
        let leveledUp = newLevel > oldLevel
        let levelUpCoins = leveledUp ? Self.levelUpCoinReward : 0
        let gemsEarned = (leveledUp && newLevel % Self.levelUpGemEvery == 0)
            ? Self.levelUpGemReward : 0
        coins += 30 + levelUpCoins
        gems += gemsEarned
        save()
        objectWillChange.send()
        return WinReward(baseCoins: 30, streakBonus: 0, xp: xp,
                         leveledUp: leveledUp, newLevel: newLevel,
                         levelUpCoins: levelUpCoins, gems: gemsEarned,
                         boosterDue: leveledUp)
    }

    // MARK: - Streak rule
    //
    // STREAK RULE (Devikon model, adapted — no hearts): restarting a level or
    // leaving a level before winning ends the current win streak. The best
    // streak is kept. Closing the app mid-level costs nothing: the saved run
    // resumes and the streak is untouched, because no leave/restart happened.
    // Restart stays free — the streak is the soft stake, not a currency.
    func endStreak() {
        guard currentWinStreak > 0 else { return }
        currentWinStreak = 0
        save()
        objectWillChange.send()
    }

    private func noteWinDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if let last = lastWinDay {
            let days = Calendar.current.dateComponents([.day], from: last, to: today).day ?? 0
            if days == 0 { return }
            dailyStreak = (days == 1) ? dailyStreak + 1 : 1
        } else {
            dailyStreak = 1
        }
        lastWinDay = today
    }

    private func save() {
        defaults.set(coins, forKey: Keys.coins)
        defaults.set(gems, forKey: Keys.gems)
        defaults.set(totalXP, forKey: Keys.totalXP)
        defaults.set(currentWinStreak, forKey: Keys.winStreak)
        defaults.set(bestWinStreak, forKey: Keys.bestWinStreak)
        defaults.set(dailyStreak, forKey: Keys.dailyStreak)
        defaults.set(chestsOpened, forKey: Keys.chestsOpened)
        if let lastWinDay {
            defaults.set(lastWinDay.timeIntervalSince1970, forKey: Keys.lastWinDay)
        }
    }
}

/// What one level win paid. `coins` is the total (base + streak + level-up).
struct WinReward: Identifiable {
    let id = UUID()
    let baseCoins: Int
    let streakBonus: Int
    let xp: Int
    let leveledUp: Bool
    let newLevel: Int
    let levelUpCoins: Int
    let gems: Int
    /// A level-up pays one Magic Pour booster. The grant itself is done by
    /// the view through StoreManager so this store never touches StoreKit.
    let boosterDue: Bool

    var coins: Int { baseCoins + streakBonus + levelUpCoins }
}
