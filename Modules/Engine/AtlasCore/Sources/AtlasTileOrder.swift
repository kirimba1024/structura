package struct AtlasPriority: Sendable {
    package let revision: UInt64
    let score: @Sendable (AtlasTileKey) -> Double

    package init(revision: UInt64 = 0, score: @escaping @Sendable (AtlasTileKey) -> Double) {
        self.revision = revision
        self.score = score
    }
}

package struct AtlasTileOrder {
    private let keys: [AtlasTileKey]
    private var pending: Set<Int>
    private var ordered: [Int] = []
    private var ranks: [Int: Int] = [:]
    private var position = 0
    private var revision: UInt64?

    package init(keys: [AtlasTileKey], assigned: [Int]) {
        self.keys = keys
        pending = Set(assigned)
    }

    package mutating func next(_ priority: AtlasPriority) -> Int? {
        guard !pending.isEmpty else { return nil }
        if revision != priority.revision {
            let scored = pending.map { (index: $0, score: priority.score(keys[$0])) }
            ordered = scored.sorted {
                $0.score == $1.score ? keys[$0.index] < keys[$1.index] : $0.score < $1.score
            }.map(\.index)
            ranks = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
            position = 0
            revision = priority.revision
        }
        while position < ordered.count, !pending.contains(ordered[position]) { position += 1 }
        return position < ordered.count ? ordered[position] : nil
    }

    package func precedes(_ first: Int, _ second: Int) -> Bool {
        ranks[first]! < ranks[second]!
    }

    package mutating func remove(_ index: Int) {
        pending.remove(index)
    }
}
