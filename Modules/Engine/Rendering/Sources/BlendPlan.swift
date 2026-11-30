import WorldModel
import simd

struct BlendColumnOrder {
    let eye: SIMD3<Double>
    let forward: SIMD3<Float>
    let parallel: Bool

    func precedes(_ a: ColumnAddress, _ b: ColumnAddress) -> Bool {
        guard a != b else { return false }
        let sign = UInt(1) << (UInt.bitWidth - 1)
        let ax = UInt(bitPattern: a.x) ^ sign
        let bx = UInt(bitPattern: b.x) ^ sign
        let az = UInt(bitPattern: a.z) ^ sign
        let bz = UInt(bitPattern: b.z) ^ sign
        let dx = ax ^ bx
        let dz = az ^ bz
        let x = dx.leadingZeroBitCount <= dz.leadingZeroBitCount
        let difference = x ? dx : dz
        let bit = UInt(1) << (UInt.bitWidth - 1 - difference.leadingZeroBitCount)
        let value = x ? ax : az
        let boundary = (value & ~(bit | (bit - 1))) | bit
        let plane = Double(Int(bitPattern: boundary ^ sign)) * 16
        let lowerFar = parallel ? (x ? forward.x : forward.z) < 0 : (x ? eye.x : eye.z) >= plane
        return value & bit == 0 ? lowerFar : !lowerFar
    }
}

enum BlendPlan {
    struct Input {
        let draw: BlendDraw
        let rank: Int
        let owner: ColumnAddress
    }

    struct Segment: Equatable {
        let source: Int
        var range: Range<Int>
    }

    static func ordered(_ inputs: [Input], columns: BlendColumnOrder) -> [Segment] {
        let batches = inputs.enumerated().flatMap { source, input in
            input.draw.batches.map { (source: source, column: $0.column, range: $0.range) }
        }.sorted {
            if $0.column != $1.column { return columns.precedes($0.column, $1.column) }
            return $0.source < $1.source
        }
        var result: [Segment] = []
        func append(_ source: Int, _ range: Range<Int>) {
            if let last = result.last, last.source == source, last.range.upperBound == range.lowerBound {
                result[result.count - 1].range = last.range.lowerBound..<range.upperBound
            } else {
                result.append(Segment(source: source, range: range))
            }
        }
        func precedes(_ a: Int, _ ai: Int, _ b: Int, _ bi: Int) -> Bool {
            let first = inputs[a]
            let second = inputs[b]
            let p = first.draw.depths[ai]
            let q = second.draw.depths[bi]
            if p != q { return p > q }
            if first.rank != second.rank { return first.rank < second.rank }
            if first.owner != second.owner { return first.owner < second.owner }
            return a < b
        }
        var begin = 0
        while begin < batches.count {
            var end = begin + 1
            while end < batches.count, batches[end].column == batches[begin].column { end += 1 }
            if end == begin + 1 {
                append(batches[begin].source, batches[begin].range)
            } else {
                var offsets = batches[begin..<end].map(\.range.lowerBound)
                while true {
                    var best = -1
                    var next = -1
                    for candidate in offsets.indices where offsets[candidate] < batches[begin + candidate].range.upperBound {
                        if best < 0 || precedes(batches[begin + candidate].source, offsets[candidate], batches[begin + best].source, offsets[best]) {
                            next = best
                            best = candidate
                        } else if next < 0 || precedes(batches[begin + candidate].source, offsets[candidate], batches[begin + next].source, offsets[next]) {
                            next = candidate
                        }
                    }
                    guard best >= 0 else { break }
                    let batch = batches[begin + best]
                    var lower = offsets[best] + 1
                    var upper = batch.range.upperBound
                    if next >= 0 {
                        let other = batches[begin + next].source
                        while lower < upper {
                            let middle = lower + (upper - lower) / 2
                            if precedes(batch.source, middle, other, offsets[next]) { lower = middle + 1 } else { upper = middle }
                        }
                    } else {
                        lower = upper
                    }
                    append(batch.source, offsets[best]..<lower)
                    offsets[best] = lower
                }
            }
            begin = end
        }
        return result
    }
}
