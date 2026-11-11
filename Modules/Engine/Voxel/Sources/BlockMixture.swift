import Foundation
import WorldModel

package struct BlockMixture: Equatable, Sendable {
    package struct Entry: Equatable, Sendable {
        package var identifier: String
        package var weight: Int
        package init(identifier: String, weight: Int = 1) {
            self.identifier = identifier
            self.weight = weight
        }
    }
    package var entries: [Entry]
    package init(entries: [Entry]) { self.entries = entries }

    package init?(expression: String) {
        guard expression.utf8.count <= 64 << 10 else { return nil }
        if expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = []
            return
        }
        let values = expression.split(separator: ";", maxSplits: 64, omittingEmptySubsequences: false)
        guard values.count <= 64 else { return nil }
        var entries: [Entry] = []
        for value in values {
            let parts = value.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let weight = parts.count == 2 ? Int(parts[0]) : 1
            guard let weight, (1...1_000_000).contains(weight), let identifier = parts.last, !identifier.isEmpty,
                (try? BlockState(identifier: identifier)) != nil
            else { return nil }
            entries.append(Entry(identifier: identifier, weight: weight))
        }
        self.entries = entries
    }

    package var expression: String { entries.map { "\($0.weight) * " + $0.identifier }.joined(separator: "; ") }
}
