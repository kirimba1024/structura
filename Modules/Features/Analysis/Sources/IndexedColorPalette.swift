import Foundation

package struct IndexedColorPalette {
    package static let capacity = Int(UInt8.max)
    package let colors: [SIMD4<UInt8>]
    package let indices: [SIMD4<UInt8>: UInt8]

    private struct Sample {
        let color: SIMD4<UInt8>
        let weight: Int
    }

    private struct Box {
        let samples: [Sample]
        let mean: SIMD4<Double>
        let axis: Int
        let error: Double

        init(_ samples: [Sample]) {
            self.samples = samples
            let total = Double(samples.reduce(0) { $0 + $1.weight })
            let mean = samples.reduce(SIMD4<Double>.zero) { $0 + SIMD4<Double>($1.color) * Double($1.weight) } / total
            self.mean = mean
            let variance = samples.reduce(SIMD4<Double>.zero) { sum, sample in
                let delta = SIMD4<Double>(sample.color) - mean
                return sum + delta * delta * Double(sample.weight)
            }
            axis = (1..<4).reduce(0) { variance[$1] > variance[$0] ? $1 : $0 }
            error = variance.x + variance.y + variance.z + variance.w
        }

        func split() -> (Self, Self) {
            let ordered = samples.sorted {
                $0.color[axis] == $1.color[axis] ? IndexedColorPalette.less($0.color, $1.color) : $0.color[axis] < $1.color[axis]
            }
            let half = ordered.reduce(0) { $0 + $1.weight } / 2
            var cut = 0
            var weight = 0
            repeat {
                weight += ordered[cut].weight
                cut += 1
            } while cut < ordered.count - 1 && weight < half
            return (Self(Array(ordered[..<cut])), Self(Array(ordered[cut...])))
        }

        var color: SIMD4<UInt8> { SIMD4((0..<4).map { UInt8(clamping: Int(mean[$0].rounded())) }) }
    }

    package init(histogram: [SIMD4<UInt8>: Int]) {
        let samples = histogram.filter { $0.value > 0 }.map { Sample(color: $0.key, weight: $0.value) }.sorted { Self.less($0.color, $1.color) }
        if samples.count <= Self.capacity {
            colors = samples.map(\.color)
        } else {
            var boxes = [Box(samples)]
            while boxes.count < Self.capacity {
                let candidates = boxes.indices.lazy.filter { boxes[$0].samples.count > 1 }
                let index = candidates.max { first, second in
                    let firstError = boxes[first].error
                    let secondError = boxes[second].error
                    return firstError == secondError ? first > second : firstError < secondError
                }
                guard let index else { break }
                let (first, second) = boxes[index].split()
                boxes[index] = first
                boxes.append(second)
            }
            colors = Set(boxes.map(\.color)).sorted(by: Self.less)
        }
        var indices: [SIMD4<UInt8>: UInt8] = [:]
        let exact = Dictionary(uniqueKeysWithValues: colors.enumerated().map { ($0.element, UInt8($0.offset + 1)) })
        for sample in samples {
            if let index = exact[sample.color] {
                indices[sample.color] = index
                continue
            }
            var nearest = 0
            var best = Int.max
            for (i, color) in colors.enumerated() {
                let error = (0..<4).reduce(0) { sum, c in
                    let delta = Int(color[c]) - Int(sample.color[c])
                    return sum + delta * delta
                }
                if error < best {
                    nearest = i
                    best = error
                }
            }
            indices[sample.color] = UInt8(nearest + 1)
        }
        self.indices = indices
    }

    private static func less(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>) -> Bool {
        (a.x, a.y, a.z, a.w) < (b.x, b.y, b.z, b.w)
    }
}
