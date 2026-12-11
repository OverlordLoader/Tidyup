import Foundation
import Combine

/// Color Assistance modes for the bottle liquid (MATCH 20 stands in every
/// mode — symbols never vanish without an alternative, and VoiceOver
/// labels stay data-driven).
///
/// - standard: clean continuous liquid, no glyphs — the new default look.
/// - symbols: the same continuous liquid with one SMALL glyph per color
///   run, centered in the run — never the old large white symbols in
///   capsules.
/// - enhancedContrast: continuous liquid plus a dark outline around each
///   run and a small glyph per run, for the hardest-to-tell pairs.
enum ColorAssistanceMode: String, CaseIterable, Identifiable {
    case standard
    case symbols
    case enhancedContrast

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "Standard"
        case .symbols: return "Symbols"
        case .enhancedContrast: return "Contrast"
        }
    }

    /// Glyphs appear in symbols and enhanced-contrast modes only.
    var showsSymbols: Bool { self != .standard }
    /// The dark run outline appears in enhanced-contrast mode only.
    var showsOutlines: Bool { self == .enhancedContrast }
}

/// Display settings (liquid assistance + animation speed), persisted in
/// UserDefaults. Separate from ProgressStore, which owns progress — this
/// owns how the game looks and moves.
final class DisplaySettings: ObservableObject {
    static let shared = DisplaySettings()

    @Published var colorAssistance: ColorAssistanceMode {
        didSet { defaults.set(colorAssistance.rawValue, forKey: Keys.colorAssistance) }
    }
    @Published var fastAnimations: Bool {
        didSet { defaults.set(fastAnimations, forKey: Keys.fastAnimations) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let colorAssistance = "tidyup.display.colorAssistance"
        static let fastAnimations = "tidyup.display.fastAnimations"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.string(forKey: Keys.colorAssistance) ?? ""
        self.colorAssistance = ColorAssistanceMode(rawValue: raw) ?? .standard
        self.fastAnimations = defaults.bool(forKey: Keys.fastAnimations)
    }

    /// Pour-phase durations scale down when fast animations are on.
    /// Normal pours total ~0.6-1.0s; fast is ~55% of that.
    var animationScale: CGFloat { fastAnimations ? 0.55 : 1.0 }
}
