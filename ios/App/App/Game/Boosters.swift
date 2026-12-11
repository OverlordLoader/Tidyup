import Foundation

/// The unified stocked booster set (MATCH 7). Magic Pour joins the same
/// inventory it already had; Undo, Hint, Shuffle, and Extra Bottle are new
/// kinds. All five share StoreManager's atomic file ledger — a crash
/// mid-spend can never duplicate or lose a booster.
///
/// Unlock: all five are available from level 1; free starter stock is
/// granted once on first launch (see StoreManager.grantStarterStockIfNeeded).
/// More comes from level-ups, daily gifts, and the wheel (Magic Pour today),
/// coin packs in the Booster Shop, and one free per optional short video
/// when out of stock (see BoosterShopView).
enum BoosterKind: String, CaseIterable, Codable {
    case undo, hint, shuffle, extraBottle, magicPour

    var name: String {
        switch self {
        case .undo: return "Undo"
        case .hint: return "Hint"
        case .shuffle: return "Shuffle"
        case .extraBottle: return "Extra Bottle"
        case .magicPour: return "Magic Pour"
        }
    }

    /// SF Symbol name, used by the booster panel and the shop.
    var icon: String {
        switch self {
        case .undo: return "arrow.uturn.backward"
        case .hint: return "lightbulb.fill"
        case .shuffle: return "shuffle"
        case .extraBottle: return "testtube.2"
        case .magicPour: return "wand.and.stars"
        }
    }

    var detail: String {
        switch self {
        case .undo: return "Take back your last pour."
        case .hint: return "Tilly names the next pour — color and tube."
        case .shuffle: return "Re-mix the board into a fresh order that can still be solved."
        case .extraBottle: return "Add a spare holder tube for the rest of the level."
        case .magicPour: return "Auto-complete a tube with legal pours."
        }
    }

    /// Free starter stock granted once on first launch. Generous on Undo so
    /// early play never feels gated — Undo used to be free and unlimited.
    var starterStock: Int {
        switch self {
        case .undo: return 10
        case .hint: return 5
        case .shuffle: return 3
        case .extraBottle: return 3
        case .magicPour: return 2
        }
    }

    /// Coin price of a pack of 3 / pack of 10, bought with earned coins
    /// only (MetaStore Sink.boosterPack). No StoreKit, no real money.
    static let pack3Count = 3
    static let pack3Price = 60
    static let pack10Count = 10
    static let pack10Price = 150
}

/// What the Hint booster suggests. Either a forward pour (solver-backed,
/// naming color and destination) or, on a dead-ended board, how many moves
/// to undo to reach a solvable board again.
struct HintSuggestion: Equatable {
    /// The suggested pour, if the board can still be solved forward.
    let move: PourMove?
    /// Moves to undo to get unstuck, when no forward solution exists.
    let undoSteps: Int
    /// The line shown to the player, e.g. "Pour Cherry onto tube 3" or
    /// "Undo 2 moves to get unstuck".
    let text: String
}
