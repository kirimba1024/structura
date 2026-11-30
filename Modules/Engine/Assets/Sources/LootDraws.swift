import CoreFoundation
import Foundation

struct LootDraws {
    struct Pool {
        let rolls: ClosedRange<Int>
        let gates: [Double]
        let weights: [Int]
        let totalWeight: Int

        init?(_ pool: [String: Any], entries: [[String: Any]], condition: LootCondition, check: () throws -> Void) throws {
            let gates = (0...3).compactMap { condition.probability(level: $0).whenEligible }
            guard gates.count == 4, let raw = pool["rolls"], let rolls = try LootCount.uniformIntegers(raw, check: check), rolls.upperBound <= 64
            else { return nil }
            var weights: [Int] = []
            for entry in entries {
                try check()
                switch entry["type"] as? String {
                case "minecraft:item", "minecraft:empty", "minecraft:loot_table": break
                case "minecraft:tag" where entries.count == 1 || entry["expand"] as? Bool != true: break
                default: return nil
                }
                if entries.count > 1 {
                    let gate = try LootCondition.read(entry, check: check)
                    guard case .constant(let enabled) = gate else { return nil }
                    if !enabled {
                        weights.append(0)
                        continue
                    }
                }
                if let raw = entry["weight"] {
                    guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let weight = Int32(exactly: number.doubleValue),
                        weight <= 1 << 24
                    else { return nil }
                    weights.append(max(0, Int(weight)))
                } else {
                    weights.append(1)
                }
            }
            let totalWeight = weights.reduce(0, +)
            guard totalWeight > 0, totalWeight <= Int(Int32.max) else { return nil }
            self.rolls = max(0, rolls.lowerBound)...max(0, rolls.upperBound)
            self.gates = gates
            self.weights = weights
            self.totalWeight = totalWeight
        }
    }

    struct Draw {
        let rolls: ClosedRange<Int>
        let pool: [Double]
        var entry: [Double]
    }

    private var draws: [Draw] = []

    func choosing(in pool: Pool, index: Int) -> Self {
        var result = self
        let ratio = Double(pool.weights[index]) / Double(pool.totalWeight)
        result.draws.append(.init(rolls: pool.rolls, pool: pool.gates, entry: Array(repeating: ratio, count: 4)))
        return result
    }

    func requiring(_ condition: LootCondition) -> Self? {
        let gates = (0...3).compactMap { condition.probability(level: $0).whenEligible }
        guard gates.count == 4, let last = draws.last else { return nil }
        var result = self
        result.draws[draws.count - 1].entry = zip(last.entry, gates).map { chance, gate in chance * gate }
        return result
    }

    func pickingOne(of count: Int) -> Self? {
        guard let last = draws.last, count > 0 else { return nil }
        var result = self
        result.draws[draws.count - 1].entry = last.entry.map { $0 / Double(count) }
        return result
    }

    func outcome(noItem: [Double], amount: ClosedRange<Int>?) -> ResourceRecipes.Outcome? {
        let chances = (0...3).map { level in
            draws.reversed().reduce(1 - noItem[level]) { hit, draw in
                let perRoll = min(1, hit * draw.entry[level])
                let total = draw.rolls.reduce(0.0) { sum, count in
                    guard count > 0 else { return sum }
                    if perRoll == 1 { return sum + 1 }
                    return sum - expm1(Double(count) * log1p(-perRoll))
                }
                return draw.pool[level] * total / Double(draw.rolls.count)
            }
        }
        guard chances.contains(where: { $0 > 0 }) else { return nil }
        var total: ClosedRange<Int>?
        if draws.contains(where: { $0.rolls.upperBound > 1 }), let amount {
            var upper = chances[0] > 0 ? amount.upperBound : 0
            let guaranteed = noItem[0] == 0 && draws.allSatisfy { $0.pool[0] == 1 && $0.entry[0] == 1 }
            var lower = guaranteed ? amount.lowerBound : 0
            for draw in draws {
                guard upper <= Int(Int32.max) / max(1, draw.rolls.upperBound) else { return nil }
                upper *= draw.rolls.upperBound
                lower *= draw.rolls.lowerBound
            }
            total = lower...upper
        }
        guard total != nil || chances.contains(where: { $0 != 1 }) else { return nil }
        return .init(chances: chances, repeatedBaseAmount: total)
    }
}
