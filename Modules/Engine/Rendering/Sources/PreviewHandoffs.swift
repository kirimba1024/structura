import WorldModel

package struct PreviewHandoffs {
    package enum Tone: Equatable, Sendable {
        case change, removal, mixed
    }
    package static let capacity = 16
    private struct Entry {
        let newestRevision: UInt64
        let bounds: [BlockSelection]
        let tone: Tone
        var required: [ColumnAddress: UInt64]
    }
    private let showsChangeBounds: Bool
    private var entries: [Entry] = []
    package private(set) var latestRevision: UInt64 = 0
    package var count: Int { entries.count }
    package var dependencyCount: Int { entries.reduce(0) { $0 + $1.required.count } }
    package init(showsChangeBounds: Bool = true) {
        self.showsChangeBounds = showsChangeBounds
    }

    @discardableResult package mutating func append(
        _ bounds: [BlockSelection], revision: UInt64, addresses: Set<ColumnAddress>, retained: Set<ColumnAddress>, installed: [ColumnAddress: UInt64],
        tone: Tone = .change
    ) -> Bool {
        guard revision > latestRevision else { return false }
        latestRevision = revision
        guard !bounds.isEmpty else { return true }
        let previous = entries.firstIndex { $0.bounds == bounds }
        if tone == .change, !showsChangeBounds {
            if let previous { entries.remove(at: previous) }
            return true
        }
        var required = Dictionary(uniqueKeysWithValues: addresses.intersection(retained).filter { installed[$0, default: 0] < revision }.map { ($0, revision) })
        if let previous {
            required = entries.remove(at: previous).required.merging(required, uniquingKeysWith: max)
        }
        if !required.isEmpty { entries.append(Entry(newestRevision: revision, bounds: bounds, tone: tone, required: required)) }
        while entries.count > Self.capacity {
            let first = entries.removeFirst()
            let second = entries.removeFirst()
            let boxes = first.bounds + second.bounds
            let bounds = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            let merged = Entry(
                newestRevision: second.newestRevision, bounds: [bounds], tone: first.tone == second.tone ? second.tone : .mixed,
                required: first.required.merging(second.required, uniquingKeysWith: max))
            entries.insert(merged, at: 0)
        }
        return true
    }

    package mutating func retire(retained: Set<ColumnAddress>, installed: [ColumnAddress: UInt64]) {
        for index in entries.indices {
            entries[index].required = entries[index].required.filter { retained.contains($0.key) && installed[$0.key, default: 0] < $0.value }
        }
        entries.removeAll { $0.required.isEmpty }
    }

    mutating func retire(through revision: UInt64) {
        entries.removeAll { $0.newestRevision <= revision }
    }

    package func bounds(excluding revision: UInt64? = nil, tone: Tone? = nil) -> [BlockSelection] {
        entries.filter { $0.newestRevision != revision && (tone == nil || $0.tone == tone) }.flatMap(\.bounds)
    }
}
