import CoreFoundation
import Foundation
import WorldModel

struct LootChance {
    enum Probability {
        case contextual
        case conditional(Double)
        case random(Double)
        case unknown

        var whenEligible: Double? {
            switch self {
            case .contextual: 1
            case .conditional(let value), .random(let value): value
            case .unknown: nil
            }
        }
    }

    let values: [Float?]
    let fixed: Bool?

    static func threshold(_ value: Float) -> Double {
        let steps = 16_777_216.0
        return ceil(Double(min(1, max(0, value))) * steps) / steps
    }
    static func constant(_ raw: Any?, check: () throws -> Void) throws -> Float? {
        try check()
        if raw is NSNumber { return try scalar(raw, check: check) }
        guard let value = raw as? [String: Any], let type = value["type"] as? String else {
            throw WorldError.invalid("Loot chance has no readable number provider")
        }
        guard type.utf8.count <= 256 else { throw WorldError.invalid("Loot chance provider identifier exceeds 256 bytes") }
        if type == "minecraft:constant" { return try scalar(value["value"], check: check) }
        return nil
    }

    static func table(_ raw: Any?, check: () throws -> Void) throws -> Self {
        guard let values = raw as? [Any], !values.isEmpty, values.count <= 64 else {
            throw WorldError.invalid("Loot chance table must contain 1–64 values")
        }
        let chances = try values.map { try scalar($0, check: check) }
        return Self(values: (0...3).map { chances[min($0, chances.count - 1)] }, fixed: fixedResult(chances))
    }

    static func enchanted(_ value: [String: Any], check: () throws -> Void) throws -> Self {
        let base = try scalar(value["unenchanted_chance"], check: check)
        guard (0...1).contains(base) else { throw WorldError.invalid("Unenchanted loot chance must be between 0 and 1") }
        let raw = value["enchanted_chance"]
        if raw is NSNumber {
            let chance = try scalar(raw, check: check)
            return Self(values: [base, chance, chance, chance], fixed: fixedResult([base, chance]))
        }
        guard let provider = raw as? [String: Any], let type = provider["type"] as? String else {
            throw WorldError.invalid("Enchanted loot chance has no readable level value")
        }
        guard type.utf8.count <= 256 else { throw WorldError.invalid("Loot chance level value identifier exceeds 256 bytes") }
        guard type == "minecraft:linear" else { return Self(values: [base, nil, nil, nil], fixed: nil) }
        let first = try scalar(provider["base"], check: check)
        let step = try scalar(provider["per_level_above_first"], check: check)
        var chances: [Float?] = [base]
        for level in 1...3 {
            try check()
            let product = Float(Double(step) * Double(level - 1))
            chances.append(Float(Double(first) + Double(product)))
        }
        let fixed: Bool?
        if base <= 0, first <= 0, step <= 0 { fixed = false } else if base >= 1, first >= 1, step >= 0 { fixed = true } else { fixed = nil }
        return Self(values: chances, fixed: fixed)
    }

    func text(enchantment: String) -> String {
        let labels = ["without " + enchantment, "I", "II", "III"]
        return "Condition chance " + zip(labels, values).map { label, value in label + ": " + (value.map(Self.percent) ?? "Unknown") }.joined(separator: "; ")
    }

    private static func fixedResult(_ values: [Float]) -> Bool? {
        if values.allSatisfy({ $0 <= 0 }) { return false }
        if values.allSatisfy({ $0 >= 1 }) { return true }
        return nil
    }

    static func percent(_ value: Float) -> String {
        let percentage = min(1, max(0, value)) * 100
        let text = String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), Double(percentage))
        let rounded = Float(text) ?? percentage
        let approximate = abs(Double(rounded) - Double(percentage)) > Double(percentage.ulp) * 2
        return (approximate ? "≈" : "") + text + "%"
    }

    private static func scalar(_ raw: Any?, check: () throws -> Void) throws -> Float {
        try check()
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.floatValue.isFinite else {
            throw WorldError.invalid("Loot chance must be a finite number")
        }
        return value.floatValue
    }
}
