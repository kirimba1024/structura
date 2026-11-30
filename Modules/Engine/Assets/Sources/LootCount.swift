import CoreFoundation
import Foundation
import Minecraft
import WorldModel

package struct LootCount: Hashable, Sendable {
    package enum Bonus: Hashable, Sendable {
        case add(ClosedRange<Int>)
        case multiply(ClosedRange<Int>)

        var text: String {
            switch self {
            case .add(let range): (range.lowerBound >= 0 ? "+" : "") + LootCount.text(range)
            case .multiply(let range): "×" + LootCount.text(range)
            }
        }

        var canReviveEmpty: Bool { if case .add(let range) = self { range.upperBound > 0 } else { false } }
        var isIdentity: Bool {
            switch self {
            case .add(let range): range == 0...0
            case .multiply(let range): range == 1...1
            }
        }
    }

    package enum Adjustment: Hashable, Sendable {
        case context(String)
        case bonus(String, [Bonus], limit: Int?)
        case explosion
        case limit(String)

        var text: String {
            switch self {
            case .context(let name): "Affected by " + name
            case .bonus(let name, let levels, let limit):
                zip(["I", "II", "III"], levels).enumerated().map { index, value in
                    (index == 0 ? name + " " : "") + value.0 + ": " + value.1.text
                }.joined(separator: "; ") + (limit.map { " (count cap: \($0))" } ?? "")
            case .explosion: "Explosions can reduce the amount"
            case .limit(let value): "Count limit: " + value
            }
        }

        var isContextual: Bool {
            switch self {
            case .context, .bonus: true
            case .explosion, .limit: false
            }
        }

        var canReviveEmpty: Bool {
            switch self {
            case .context: true
            case .bonus(_, let levels, _): levels.contains(where: \.canReviveEmpty)
            case .explosion, .limit: false
            }
        }
    }

    private struct Enchanted: Hashable, Sendable {
        let identifier: String
        let name: String
        var levels: [ClosedRange<Int>?]
    }

    package private(set) var range: ClosedRange<Int>?
    package private(set) var adjustments: [Adjustment]
    private var enchanted: Enchanted?
    private var evaluatesBonuses: Bool

    package init(range: ClosedRange<Int>? = 1...1, adjustments: [Adjustment] = []) {
        self.range = range
        self.adjustments = adjustments
        evaluatesBonuses = adjustments.isEmpty
    }

    package var text: String { range.map(Self.text) ?? "Unknown" }
    package var details: [String] { adjustments.map(\.text) }
    package var resultDetails: [String] {
        guard let enchanted else { return details }
        let totals = zip(["I", "II", "III"], enchanted.levels).enumerated().map { index, value in
            (index == 0 ? "With " + enchanted.name + " " : "") + value.0 + ": " + (value.1.map(Self.text) ?? "Unknown")
        }.joined(separator: "; ")
        return [totals]
            + adjustments.compactMap { adjustment in
                if case .bonus(let name, _, let limit) = adjustment {
                    return limit.map { name + " rule count cap: \($0)" }
                }
                return adjustment.text
            }
    }
    var canProduceItems: Bool {
        range?.upperBound != 0 || adjustments.contains(where: \.canReviveEmpty)
    }

    package static func text(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound ? String(range.lowerBound) : "\(range.lowerBound)–\(range.upperBound)"
    }

    static func integerRange(_ raw: Any, check: () throws -> Void) throws -> ClosedRange<Int>? {
        var budget = 256
        return try Number.read(raw, budget: &budget, check: check).integers()
    }

    static func uniformIntegers(_ raw: Any, check: () throws -> Void) throws -> ClosedRange<Int>? {
        var budget = 256
        return try Number.read(raw, budget: &budget, check: check).uniformIntegers()
    }

    static func noItemChances(_ effects: [[String: Any]], check: () throws -> Void) throws -> [Double]? {
        var counts = 1...1
        var increase: Number?
        var budget = 256
        for effect in effects {
            try check()
            let condition = try LootCondition.read(effect, check: check)
            if condition.isNever { continue }
            switch effect["function"] as? String {
            case "minecraft:set_count":
                guard case .constant(true) = condition, effect["add"] as? Bool != true, let raw = effect["count"],
                    let range = try Number.read(raw, budget: &budget, check: check).uniformIntegers()
                else { return nil }
                counts = range
                increase = nil
            case "minecraft:enchanted_count_increase", "minecraft:looting_enchant":
                guard case .constant(true) = condition, increase == nil,
                    (effect["enchantment"] as? String ?? "minecraft:looting") == "minecraft:looting", let raw = effect["count"]
                else { return nil }
                increase = try Number.read(raw, budget: &budget, check: check)
            case "minecraft:furnace_smelt":
                guard !condition.hasRandomChance, counts.lowerBound > 0 else { return nil }
            case "minecraft:set_potion", "minecraft:set_ominous_bottle_amplifier", "minecraft:copy_components", "minecraft:copy_state":
                break
            default:
                return nil
            }
        }
        let zeroCount = max(0, min(0, counts.upperBound) - counts.lowerBound + 1)
        let base = Double(zeroCount) / Double(counts.count)
        guard let increase, base > 0 else { return Array(repeating: base, count: 4) }
        guard let bounds = try increase.floats(), bounds.lowerBound >= 0, bounds.upperBound <= Float(Int32.max) / 4 else { return nil }
        var chances = [base]
        for level in 1...3 {
            guard let zeroBonus = try increase.zeroBonusChance(level: level, check: check) else { return nil }
            chances.append(base * zeroBonus)
        }
        return chances
    }

    func nonempty() -> Self {
        var result = self
        result.range = range.flatMap { $0.upperBound > 0 ? max(1, $0.lowerBound)...$0.upperBound : nil }
        if let enchanted {
            result.enchanted!.levels = enchanted.levels.map { value in
                value.map { $0.upperBound > 0 ? max(1, $0.lowerBound)...$0.upperBound : 0...0 }
            }
        }
        return result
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
        func contextName(_ identifier: String) throws -> String {
            guard identifier.utf8.count <= 256 else { throw WorldError.invalid("Loot amount context identifier exceeds 256 bytes") }
            return identifier.split(separator: ":").last.map(String.init)?.replacingOccurrences(of: "_", with: " ").capitalized ?? identifier
        }
        func integer(_ raw: Any?) throws -> Int {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite,
                value.doubleValue.rounded(.towardZero) == value.doubleValue,
                value.doubleValue >= Double(Int32.min), value.doubleValue <= Double(Int32.max)
            else { throw WorldError.invalid("Loot bonus parameter must be a 32-bit integer") }
            return value.intValue
        }
        func bonus(_ identifier: String, limit: Int? = nil, atLevel: (Int) throws -> Bonus?) throws {
            let name = try contextName(identifier)
            var levels: [Bonus] = []
            for level in 1...3 {
                try check()
                guard let value = try atLevel(level) else {
                    result.enchanted = nil
                    result.evaluatesBonuses = false
                    let adjustment = Adjustment.context(name)
                    if !result.adjustments.contains(adjustment) { result.adjustments.append(adjustment) }
                    return
                }
                levels.append(value)
            }
            guard limit != nil || !levels.allSatisfy(\.isIdentity) else { return }
            result.adjustments.append(.bonus(name, levels, limit: limit))
            guard result.evaluatesBonuses else { return }
            let id = ResourceIdentifier(identifier)
            if result.enchanted == nil {
                result.enchanted = Enchanted(
                    identifier: id.identifier, name: id.namespace == "minecraft" ? name : id.identifier, levels: Array(repeating: result.range, count: 3))
            }
            guard result.enchanted?.identifier == id.identifier else {
                result.enchanted = nil
                result.evaluatesBonuses = false
                return
            }
            for index in levels.indices {
                let current = result.enchanted!.levels[index]
                let updated: ClosedRange<Int>?
                switch levels[index] {
                case .add(let count): updated = Self.add(current, count)
                case .multiply(let factor): updated = Self.multiply(current, factor)
                }
                if let limit, let updated {
                    result.enchanted!.levels[index] = min(limit, updated.lowerBound)...min(limit, updated.upperBound)
                } else {
                    result.enchanted!.levels[index] = updated
                }
            }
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
                if let enchanted = result.enchanted { result.enchanted!.levels = enchanted.levels.map { Self.add($0, value) } }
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
            let unknown = limits?["min"] != nil && minimum == nil || limits?["max"] != nil && maximum == nil || inconsistent
            func clamp(_ value: ClosedRange<Int>?) throws -> ClosedRange<Int>? {
                guard !unknown else { return nil }
                var lower = value?.lowerBound ?? 0
                var upper = value?.upperBound ?? Int(Int32.max)
                if let minimum {
                    lower = max(lower, minimum.lowerBound)
                    upper = max(upper, minimum.upperBound)
                }
                if let maximum {
                    lower = min(lower, maximum.lowerBound)
                    upper = min(upper, maximum.upperBound)
                }
                guard lower <= upper else { throw WorldError.invalid("Loot amount limits are reversed") }
                return Self.nonnegative(lower...upper)
            }
            result.range = try clamp(result.range)
            if let enchanted = result.enchanted { result.enchanted!.levels = try enchanted.levels.map(clamp) }
            if let maximum, maximum.upperBound <= 0 {
                result.adjustments.removeAll(where: \.isContextual)
                result.enchanted = nil
                result.evaluatesBonuses = result.range == 0...0
            }
            if !result.adjustments.isEmpty {
                let label = minimum.map(Self.text) ?? (limits?["min"] == nil ? "0" : "unknown")
                let cap = maximum.map(Self.text) ?? (limits?["max"] == nil ? "unbounded" : "unknown")
                result.adjustments.append(.limit(label + "…" + cap))
            }
        case "minecraft:enchanted_count_increase", "minecraft:looting_enchant":
            let count = try number(effect["count"]).floats()
            let limit = try effect["limit"].map(integer).flatMap { $0 > 0 ? $0 : nil }
            try bonus(effect["enchantment"] as? String ?? "minecraft:looting", limit: limit) { level in
                guard let count else { return nil }
                let lower = Number.round(Float(Double(count.lowerBound) * Double(level)))
                let upper = Number.round(Float(Double(count.upperBound) * Double(level)))
                return .add(lower...upper)
            }
        case "minecraft:apply_bonus":
            let parameters = effect["parameters"] as? [String: Any] ?? [:]
            let enchantment = effect["enchantment"] as? String ?? "minecraft:fortune"
            switch effect["formula"] as? String {
            case "minecraft:ore_drops":
                if !result.canProduceItems { return result }
                try bonus(enchantment) { .multiply(1...($0 + 1)) }
            case "minecraft:uniform_bonus_count":
                let multiplier = try integer(parameters["bonusMultiplier"])
                try bonus(enchantment) { level in
                    let maximum = multiplier * level
                    guard maximum >= 0, maximum < Int(Int32.max) else { return nil }
                    return .add(0...maximum)
                }
            case "minecraft:binomial_with_bonus_count":
                let extra = try integer(parameters["extra"])
                let probability = try number(parameters["probability"]).floats()
                let base = Number.binomialBounds(extra...extra, probability)
                result.range = Self.add(result.range, base)
                if let enchanted = result.enchanted { result.enchanted!.levels = enchanted.levels.map { Self.add($0, base) } }
                try bonus(enchantment) { level in
                    guard extra + level <= Int(Int32.max) else { return nil }
                    let additional = max(0, extra + level) - max(0, extra)
                    return Number.binomialBounds(additional...additional, probability).map(Bonus.add)
                }
            default:
                result.range = nil
                result.enchanted = nil
                result.evaluatesBonuses = false
                let adjustment = Adjustment.context(try contextName(enchantment))
                if !result.adjustments.contains(adjustment) { result.adjustments.append(adjustment) }
            }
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

    private static func multiply(_ first: ClosedRange<Int>?, _ second: ClosedRange<Int>) -> ClosedRange<Int>? {
        guard let first else { return nil }
        let lower = first.lowerBound * second.lowerBound
        let upper = first.upperBound * second.upperBound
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
                let count = Self.round(value)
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

        func uniformIntegers() throws -> ClosedRange<Int>? {
            switch self {
            case .constant, .uniform(.constant, .constant): try integers()
            default: nil
            }
        }

        func zeroBonusChance(level: Int, check: () throws -> Void) throws -> Double? {
            switch self {
            case .constant(let value): return Self.round(value * Float(level)) == 0 ? 1 : 0
            case .uniform(.constant(let lower), .constant(let upper)):
                if lower >= upper { return Self.round(lower * Float(level)) == 0 ? 1 : 0 }
                let steps = 1 << 24
                var start = 0
                var end = steps
                while start < end {
                    try check()
                    let middle = (start + end) / 2
                    let fraction = Float(middle) / Float(steps)
                    let value = lower + fraction * (upper - lower)
                    if Self.round(value * Float(level)) == 0 {
                        start = middle + 1
                    } else {
                        end = middle
                    }
                }
                return Double(start) / Double(steps)
            default: return nil
            }
        }

        func floats() throws -> ClosedRange<Float>? {
            switch self {
            case .constant(let value): return value...value
            case .uniform(let minimum, let maximum):
                guard let lower = try minimum.floats(), let upper = try maximum.floats() else { return nil }
                guard lower.lowerBound == lower.upperBound, upper.lowerBound == upper.upperBound else { return nil }
                if lower.lowerBound >= upper.upperBound { return lower }
                let width = Float(Double(upper.upperBound) - Double(lower.lowerBound))
                let product = Float(Double(Float(1).nextDown) * Double(width))
                let highest = Float(Double(product) + Double(lower.lowerBound))
                guard highest.isFinite else { return nil }
                return lower.lowerBound...max(lower.lowerBound, highest)
            case .binomial:
                return try integers().map { Float($0.lowerBound)...Float($0.upperBound) }
            case .unknown: return nil
            }
        }

        static func round(_ value: Float) -> Int {
            Int(min(Double(Int32.max), max(Double(Int32.min), floor(Double(value) + 0.5))))
        }

        static func binomialBounds(_ trials: ClosedRange<Int>?, _ probability: ClosedRange<Float>?) -> ClosedRange<Int>? {
            guard let trials, let probability else { return nil }
            let minimum = probability.lowerBound >= 1 ? max(0, trials.lowerBound) : 0
            let maximum = probability.upperBound > 0 ? max(0, trials.upperBound) : 0
            return minimum...maximum
        }
    }
}
