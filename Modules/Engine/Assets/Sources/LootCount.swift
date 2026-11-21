import CoreFoundation
import Foundation
import WorldModel

package struct LootCount: Hashable, Sendable {
    package enum Adjustment: Hashable, Sendable {
        case context(String)
        case explosion
        case limit(String)

        var text: String {
            switch self {
            case .context(let name): "Affected by " + name
            case .explosion: "Explosions can reduce the amount"
            case .limit(let value): "Count limit: " + value
            }
        }
    }

    package var range: ClosedRange<Int>?
    package var adjustments: [Adjustment]

    package init(range: ClosedRange<Int>? = 1...1, adjustments: [Adjustment] = []) {
        self.range = range
        self.adjustments = adjustments
    }

    package var text: String { range.map(Self.text) ?? "Unknown" }
    package var details: [String] { adjustments.map(\.text) }
    var canProduceItems: Bool {
        range?.upperBound != 0 || adjustments.contains { if case .context = $0 { true } else { false } }
    }

    package static func text(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound ? String(range.lowerBound) : "\(range.lowerBound)–\(range.upperBound)"
    }

    static func rolls(_ pool: [String: Any], check: () throws -> Void) throws -> Self {
        var budget = 256
        let value = try pool["rolls"].flatMap { try Number.read($0, budget: &budget, check: check).integers() }
        var result = Self(range: value.map(Self.nonnegative))
        if let bonus = pool["bonus_rolls"] {
            let bounds = try Number.read(bonus, budget: &budget, check: check).floats()
            if bounds != 0...0 { result.adjustments.append(.context("Luck")) }
        }
        return result
    }

    func applying(_ effect: [String: Any], check: () throws -> Void) throws -> Self? {
        try check()
        var result = self
        var budget = 256
        func number(_ raw: Any?) throws -> Number {
            guard let raw else { throw WorldError.invalid("Loot amount rule is missing a number provider") }
            return try Number.read(raw, budget: &budget, check: check)
        }
        func context(_ identifier: String) throws {
            guard identifier.utf8.count <= 256 else { throw WorldError.invalid("Loot amount context identifier exceeds 256 bytes") }
            let name = identifier.split(separator: ":").last.map(String.init)?.replacingOccurrences(of: "_", with: " ").capitalized ?? identifier
            let adjustment = Adjustment.context(name)
            if !result.adjustments.contains(adjustment) { result.adjustments.append(adjustment) }
        }
        switch effect["function"] as? String {
        case "minecraft:set_count":
            let value = try number(effect["count"]).integers()
            let add: Bool
            if let raw = effect["add"] {
                guard let boolean = raw as? NSNumber, CFGetTypeID(boolean) == CFBooleanGetTypeID() else {
                    throw WorldError.invalid("Loot set_count add must be a Boolean")
                }
                add = boolean.boolValue
            } else {
                add = false
            }
            if add {
                result.range = Self.add(result.range, value)
            } else {
                result = Self(range: value.map(Self.nonnegative))
            }
        case "minecraft:limit_count":
            guard let raw = effect["limit"] else { throw WorldError.invalid("Loot limit_count is missing its limit") }
            let limits = raw as? [String: Any]
            let minimum: ClosedRange<Int>?
            let maximum: ClosedRange<Int>?
            if let limits {
                minimum = try limits["min"].flatMap { try number($0).integers() }
                maximum = try limits["max"].flatMap { try number($0).integers() }
            } else {
                let count = try number(raw).integers()
                minimum = count
                maximum = count
            }
            let inconsistent = minimum.map { low in maximum.map { low.upperBound > $0.lowerBound } ?? false } ?? false
            if limits?["min"] != nil && minimum == nil || limits?["max"] != nil && maximum == nil || inconsistent {
                result.range = nil
            } else {
                var lower = result.range?.lowerBound ?? 0
                var upper = result.range?.upperBound ?? Int(Int32.max)
                if let minimum {
                    lower = max(lower, minimum.lowerBound)
                    upper = max(upper, minimum.upperBound)
                }
                if let maximum {
                    lower = min(lower, maximum.lowerBound)
                    upper = min(upper, maximum.upperBound)
                }
                guard lower <= upper else { throw WorldError.invalid("Loot amount limits are reversed") }
                result.range = Self.nonnegative(lower...upper)
            }
            if let maximum, maximum.upperBound <= 0 {
                result.adjustments.removeAll { if case .context = $0 { true } else { false } }
            }
            if !result.adjustments.isEmpty {
                let label = minimum.map(Self.text) ?? (limits?["min"] == nil ? "0" : "unknown")
                let cap = maximum.map(Self.text) ?? (limits?["max"] == nil ? "unbounded" : "unknown")
                result.adjustments.append(.limit(label + "…" + cap))
            }
        case "minecraft:enchanted_count_increase", "minecraft:looting_enchant":
            let bonus = try number(effect["count"]).floats()
            if bonus == 0...0 || result.range?.upperBound == 0 && bonus.map({ $0.upperBound <= 0 }) == true { return result }
            try context(effect["enchantment"] as? String ?? "minecraft:looting")
        case "minecraft:apply_bonus":
            let parameters = effect["parameters"] as? [String: Any] ?? [:]
            switch effect["formula"] as? String {
            case "minecraft:ore_drops":
                if result.range?.upperBound == 0 { return result }
            case "minecraft:uniform_bonus_count": _ = try number(parameters["bonusMultiplier"])
            case "minecraft:binomial_with_bonus_count":
                let trials = try number(parameters["extra"]).integers()
                let probability = try number(parameters["probability"]).floats()
                result.range = Self.add(result.range, Number.binomialBounds(trials, probability))
            default: result.range = nil
            }
            try context(effect["enchantment"] as? String ?? "minecraft:fortune")
        case "minecraft:explosion_decay":
            if !result.adjustments.contains(.explosion) { result.adjustments.append(.explosion) }
        default: return nil
        }
        return result
    }

    private static func nonnegative(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        max(0, range.lowerBound)...max(0, range.upperBound)
    }

    private static func add(_ first: ClosedRange<Int>?, _ second: ClosedRange<Int>?) -> ClosedRange<Int>? {
        guard let first, let second else { return nil }
        let lower = first.lowerBound + second.lowerBound
        let upper = first.upperBound + second.upperBound
        guard lower >= Int(Int32.min), upper <= Int(Int32.max) else { return nil }
        return nonnegative(lower...upper)
    }

    private indirect enum Number {
        case constant(Float)
        case uniform(Number, Number)
        case binomial(Number, Number)
        case unknown

        static func read(_ raw: Any, budget: inout Int, depth: Int = 0, check: () throws -> Void) throws -> Self {
            try check()
            budget -= 1
            guard budget >= 0, depth < 16 else { throw WorldError.invalid("Loot number provider exceeds 256 nodes or 16 levels") }
            if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                guard number.floatValue.isFinite else { throw WorldError.invalid("Loot number must be finite") }
                return .constant(number.floatValue)
            }
            guard let value = raw as? [String: Any], let type = value["type"] as? String else {
                throw WorldError.invalid("Loot number provider is invalid")
            }
            func child(_ key: String) throws -> Self {
                guard let raw = value[key] else { throw WorldError.invalid("Loot number provider is missing " + key) }
                return try read(raw, budget: &budget, depth: depth + 1, check: check)
            }
            switch type {
            case "minecraft:constant":
                let value = try child("value")
                guard case .constant = value else { throw WorldError.invalid("Constant loot number must contain a number") }
                return value
            case "minecraft:uniform": return try .uniform(child("min"), child("max"))
            case "minecraft:binomial": return try .binomial(child("n"), child("p"))
            default: return .unknown
            }
        }

        func integers() throws -> ClosedRange<Int>? {
            switch self {
            case .constant(let value):
                let rounded = min(Double(Int32.max), max(Double(Int32.min), floor(Double(value) + 0.5)))
                let count = Int(rounded)
                return count...count
            case .uniform(let minimum, let maximum):
                guard let lower = try minimum.integers(), let upper = try maximum.integers() else { return nil }
                let highest = max(lower.upperBound, upper.upperBound)
                guard highest - lower.lowerBound < Int(Int32.max) else {
                    if lower.lowerBound == lower.upperBound, upper.lowerBound == upper.upperBound {
                        throw WorldError.invalid("Loot uniform integer range overflows its random bound")
                    }
                    return nil
                }
                return lower.lowerBound...highest
            case .binomial(let trials, let probability): return try Self.binomialBounds(trials.integers(), probability.floats())
            case .unknown: return nil
            }
        }

        func floats() throws -> ClosedRange<Float>? {
            switch self {
            case .constant(let value): return value...value
            case .uniform(let minimum, let maximum):
                guard let lower = try minimum.floats(), let upper = try maximum.floats() else { return nil }
                return lower.lowerBound...max(lower.upperBound, upper.upperBound)
            case .binomial:
                return try integers().map { Float($0.lowerBound)...Float($0.upperBound) }
            case .unknown: return nil
            }
        }

        static func binomialBounds(_ trials: ClosedRange<Int>?, _ probability: ClosedRange<Float>?) -> ClosedRange<Int>? {
            guard let trials, let probability else { return nil }
            let minimum = probability.lowerBound >= 1 ? max(0, trials.lowerBound) : 0
            let maximum = probability.upperBound > 0 ? max(0, trials.upperBound) : 0
            return minimum...maximum
        }
    }
}
