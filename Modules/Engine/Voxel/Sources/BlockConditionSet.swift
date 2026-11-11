import Foundation
import WorldModel

package struct BlockConditionSet: Equatable, Sendable {
    package enum Contents: String, CaseIterable, Sendable { case any, air, solid }
    package var included: [String] = []
    package var excluded: [String] = []
    package var contents = Contents.any
    package var height: ClosedRange<Int>?
    package var properties: [String: String] = [:]

    package init() {}

    package init?(expression: String) {
        guard let predicate = try? BlockExpression.predicate(expression) else { return nil }
        self.init()
        guard read(predicate), included.count <= 64, excluded.count <= 64, properties.count <= 64 else { return nil }
    }

    package var expression: String {
        var terms: [String] = []
        if contents != .any { terms.append(contents.rawValue) }
        if let height { terms.append("y=\(height.lowerBound)..\(height.upperBound)") }
        terms += properties.keys.sorted().map { "@" + $0 + "=" + properties[$0]! }
        terms += excluded.map { "!" + $0 }
        if included.isEmpty { return terms.joined(separator: " & ") }
        return included.map { ([$0] + terms).joined(separator: " & ") }.joined(separator: " | ")
    }

    private mutating func read(_ predicate: BlockPredicate) -> Bool {
        switch predicate {
        case .any: return true
        case .name(let value):
            guard included.isEmpty else { return false }
            included = [value]
        case .state(let value):
            guard included.isEmpty else { return false }
            included = [value.identifier]
        case .air, .solid:
            let next: Contents = if case .air = predicate { .air } else { .solid }
            guard contents == .any || contents == next else { return false }
            contents = next
        case .height(let value):
            if let height {
                let lower = max(height.lowerBound, value.lowerBound)
                let upper = min(height.upperBound, value.upperBound)
                guard lower <= upper else { return false }
                self.height = lower...upper
            } else {
                height = value
            }
        case .property(let key, let value):
            guard properties[key] == nil || properties[key] == value else { return false }
            properties[key] = value
        case .not(let value):
            let names: [String]
            switch value {
            case .name(let name): names = [name]
            case .state(let state): names = [state.identifier]
            case .oneOf(let values):
                names = values.compactMap { value in
                    switch value {
                    case .name(let name): name
                    case .state(let state): state.identifier
                    default: nil
                    }
                }
                guard names.count == values.count else { return false }
            default: return false
            }
            excluded += names.filter { !excluded.contains($0) }
        case .all(let values):
            for value in values { guard read(value) else { return false } }
        case .oneOf(let values):
            guard included.isEmpty, !values.isEmpty else { return false }
            var common: Self?
            var names: [String] = []
            for value in values {
                var branch = Self()
                guard branch.read(value), !branch.included.isEmpty else { return false }
                names += branch.included
                branch.included = []
                if let common { guard common == branch else { return false } } else { common = branch }
            }
            guard let common else { return false }
            for name in names where !included.contains(name) { included.append(name) }
            var constraints = common
            constraints.included = []
            guard readConstraints(constraints) else { return false }
        case .hasBlockEntity, .nbt: return false
        }
        return true
    }

    private mutating func readConstraints(_ value: Self) -> Bool {
        if value.contents != .any {
            guard read(value.contents == .air ? .air : .solid) else { return false }
        }
        if let height = value.height, !read(.height(height)) { return false }
        for (key, value) in value.properties { guard read(.property(key, value)) else { return false } }
        excluded += value.excluded.filter { !excluded.contains($0) }
        return true
    }
}
