import Foundation
import Combine

/// Persists level progress locally. No accounts, no network, no tracking.
final class ProgressStore: ObservableObject {
    static let shared = ProgressStore()

    /// How many levels are unlocked (1-based count; level indexes are 0-based).
    @Published private(set) var unlocked: Int
    @Published private(set) var stars: [Int: Int]
    @Published private(set) var recoveryNotice: String?
    private let defaults: UserDefaults
    @Published var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Keys.sound) }
    }

    private enum Keys {
        static let unlocked = "tidyup.unlocked"
        static let stars = "tidyup.stars"
        static let sound = "tidyup.sound"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.integer(forKey: Keys.unlocked)
        self.unlocked = saved <= 0 ? 1 : min(saved, LevelGenerator.totalLevels)
        if let data = defaults.data(forKey: Keys.stars),
           let decoded = try? JSONDecoder().decode([Int: Int].self, from: data) {
            self.stars = decoded
        } else {
            self.stars = [:]
        }
        self.soundEnabled = defaults.object(forKey: Keys.sound) as? Bool ?? true
        #if DEBUG
        // UI-test seed: `-tidyup.uiCompletedLevels N` presents N
        // completed levels (0 = bare cabinet, 100 = Master
        // Cabinet) for restoration captures. In-memory only —
        // never saved — and DEBUG-only, so no shipped build can
        // be seeded. The unlocked launch-arg alone caps at 99
        // completed (sequential derivation), so 10/10 was
        // previously uncapturable.
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing"),
           let i = args.firstIndex(of: "-tidyup.uiCompletedLevels"),
           i + 1 < args.count, let n = Int(args[i + 1]) {
            let completed = min(max(n, 0), LevelGenerator.totalLevels)
            self.stars = Dictionary(uniqueKeysWithValues:
                (0..<completed).map { ($0, 1) })
            self.unlocked = min(completed + 1, LevelGenerator.totalLevels)
        }
        #endif
    }

    func stars(for level: Int) -> Int { stars[level] ?? 0 }

    var totalStars: Int { stars.values.reduce(0, +) }

    func recordWin(level: Int, stars earned: Int) {
        if earned > (stars[level] ?? 0) {
            stars[level] = earned
        }
        if level + 1 < LevelGenerator.totalLevels {
            unlocked = max(unlocked, min(level + 2, LevelGenerator.totalLevels))
        }
        save()
        objectWillChange.send()
    }

    func resetAll() {
        unlocked = 1
        stars = [:]
        for level in 0..<LevelGenerator.totalLevels { clearRun(level: level) }
        save()
        objectWillChange.send()
    }

    private func save() {
        defaults.set(unlocked, forKey: Keys.unlocked)
        if let data = try? JSONEncoder().encode(stars) {
            defaults.set(data, forKey: Keys.stars)
        }
    }

    func loadRun(level: Int) -> SavedRun? {
        guard let data = defaults.data(forKey: "tidyup.run.\(level)") else { return nil }
        guard let run = try? JSONDecoder().decode(SavedRun.self, from: data) else {
            preserveInvalidRun(level: level)
            return nil
        }
        return run
    }

    func saveRun(level: Int, run: SavedRun) {
        if let data = try? JSONEncoder().encode(run) {
            defaults.set(data, forKey: "tidyup.run.\(level)")
        }
    }

    func clearRun(level: Int) { defaults.removeObject(forKey: "tidyup.run.\(level)") }

    func preserveInvalidRun(level: Int) {
        if let data = defaults.data(forKey: "tidyup.run.\(level)") {
            defaults.set(data, forKey: "tidyup.run.recovery.\(level).\(UUID().uuidString)")
        }
        clearRun(level: level)
        recoveryNotice = "This unfinished level could not be restored, so it has restarted. Your stars and boosters are unchanged, and the old save has been kept for recovery."
    }

    func acknowledgeRecovery() { recoveryNotice = nil }
}
