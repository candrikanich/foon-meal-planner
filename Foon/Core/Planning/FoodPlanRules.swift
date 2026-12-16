import Foundation

/// The two food rules that steer what Build my week picks, rather than what it skips (docs/spec.md → Food rules, #410):
/// keep weeknights quick, and meat-free nights. They sit in the same `households.settings.food_rules` list as the skip
/// rules, which is how the one `set_food_rule` function writes all of them under one lock.
enum PlanRule: Equatable, Sendable {
    /// ISO weekdays to keep quick. Empty turns the rule off.
    case quickWeeknights(Set<Int>)
    /// How many nights a week to fill with dishes whose ingredients have no meat or fish, 0 to 7. Zero turns it off.
    case meatFreeNights(Int)

    /// Monday to Thursday, what turning the rule on starts with.
    static let defaultQuickWeekdays: Set<Int> = [1, 2, 3, 4]
    static let meatFreeRange = 0...7

    /// What `set_food_rule` is told, and what it keeps: null takes the rule away.
    var serverValues: (avoid: String, onNights: String?) {
        switch self {
        case .quickWeeknights(let days):
            ("quick_weeknights", days.isEmpty ? nil : days.sorted().map(String.init).joined(separator: ","))
        case .meatFreeNights(let count):
            ("meat_free_nights", count > 0 ? String(count) : nil)
        }
    }
}

/// The whole `food_rules` list as the server holds it, read leniently: an entry this version can't read is skipped here
/// (the server keeps it), and one bad entry doesn't cost the rest.
struct FoodRuleBook: Equatable, Sendable, Decodable {
    /// What the household skips, and when.
    var rules: [FoodRule] = []
    /// Empty when the rule is off.
    var quickWeekdays: Set<Int> = []
    var meatFreeNights = 0

    init(rules: [FoodRule] = [], quickWeekdays: Set<Int> = [], meatFreeNights: Int = 0) {
        (self.rules, self.quickWeekdays, self.meatFreeNights) = (rules, quickWeekdays, meatFreeNights)
    }

    private struct Planning: Decodable {
        let avoid: String
        let days: [Int]?
        let count: Int?
    }

    private struct Entry: Decodable {
        let rule: FoodRule?
        let planning: Planning?

        init(from decoder: Decoder) throws {
            rule = try? FoodRule(from: decoder)
            planning = try? Planning(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        while !container.isAtEnd {
            let entry = try container.decode(Entry.self)
            if let rule = entry.rule {
                rules.append(rule)
            } else if let planning = entry.planning {
                switch planning.avoid {
                case "quick_weeknights":
                    quickWeekdays = Set((planning.days ?? []).filter { (1...7).contains($0) })
                case "meat_free_nights":
                    meatFreeNights = min(max(planning.count ?? 0, PlanRule.meatFreeRange.lowerBound), PlanRule.meatFreeRange.upperBound)
                default: break
                }
            }
        }
    }
}

extension LibraryMeal {
    /// A dish that takes an hour or more, by its own cook time. Without one Foon can't tell, so it isn't called full effort,
    /// and a dish tagged Quick never is.
    static let fullEffortMinutes = 60

    var isFullEffort: Bool {
        !tags.contains(.quick) && (cookMinutes ?? 0) >= Self.fullEffortMinutes
    }
}

extension FoodRuleMatcher {
    /// A dish Foon can go as far as calling meat-free: it lists ingredients, and nothing in its name, its ingredients or its
    /// sides reads as meat, fish or shellfish, by the same keyword matching as the food rules and the allergy flags. A dish
    /// that lists nothing can't be checked, so it isn't one. It can still be wrong (a "Sunday special" with a hidden broth),
    /// so the chip says it goes by ingredients.
    static func isMeatFree(_ meal: LibraryMeal, library: [LibraryMeal]) -> Bool {
        guard !meal.ingredients.isEmpty else { return false }
        func clean(_ line: String) -> Bool {
            !looksLikeMeat([line]) && AllergyMatcher.allergens(in: line).isDisjoint(with: [.fish, .shellfish])
        }
        // A library side is served too: its name counts, and one that lists nothing can't be checked. A retired one isn't
        // served; one missing from the library isn't known, so it can't be called clean.
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for case .meal(let id) in meal.sides {
            guard let side = byID[id] else { return false }
            if side.status == .retired { continue }
            if side.ingredients.isEmpty || !clean(side.name) { return false }
        }
        return ([meal.name] + ShoppingLines.lines(for: meal, library: library).map(\.name)).allSatisfy(clean)
    }
}
