import Foundation
import WorldModel

package enum JavaBlockCollision {
    package struct Box: Sendable {
        package let lower: SIMD3<Double>
        package let upper: SIMD3<Double>
    }

    package enum Shape: Sendable {
        case empty, cube
        case boxes([Box])
        case needsContext, unknown
    }

    package struct Overhang: Sendable {
        package let neighbor: SIMD3<Int>
        package let extent: Box
    }

    private struct Rule: Decodable, Sendable {
        let base: Int
        let variants: [String: Int]
    }

    private struct Resource: Decodable {
        let blocks: [Int: [String: Rule]]
        let shapes: [[[Double]]]
    }

    private struct Profiles: Sendable {
        let blocks: [Int: [String: Rule]]
        let shapes: [Shape]
        let overhangs: [Overhang]
    }

    private static let profiles = Result<Profiles, Error> {
        guard let file = Bundle.module.url(forResource: "JavaBlockCollision.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified block collision shapes are missing")
        }
        let resource = try JSONDecoder().decode(Resource.self, from: Inflater.decode(Data(contentsOf: file)))
        guard resource.shapes.count > 2, resource.shapes[0].isEmpty, resource.shapes[1] == [[0, 0, 0, 1, 1, 1]], !resource.blocks.isEmpty,
            resource.blocks.values.allSatisfy({
                !$0.isEmpty
                    && $0.values.allSatisfy { rule in
                        ([rule.base] + rule.variants.values).allSatisfy { $0 == -1 || resource.shapes.indices.contains($0) }
                    }
            })
        else { throw WorldError.invalid("Verified block collision shapes are invalid") }

        var lower = SIMD3<Double>.zero
        var upper = SIMD3<Double>(repeating: 1)
        var shapes: [Shape] = [.empty, .cube]
        for shape in resource.shapes.dropFirst(2) {
            var boxes: [Box] = []
            for values in shape {
                guard values.count == 6, (0..<3).allSatisfy({ -1 < values[$0] && values[$0] < values[$0 + 3] && values[$0 + 3] < 2 }),
                    (0..<3).filter({ values[$0] < 0 || values[$0 + 3] > 1 }).count <= 1
                else { throw WorldError.invalid("Verified block collision bounds are invalid") }
                let box = Box(lower: SIMD3(values[0], values[1], values[2]), upper: SIMD3(values[3], values[4], values[5]))
                for axis in 0..<3 {
                    lower[axis] = min(lower[axis], box.lower[axis])
                    upper[axis] = max(upper[axis], box.upper[axis])
                }
                boxes.append(box)
            }
            shapes.append(.boxes(boxes))
        }

        var overhangs: [Overhang] = []
        for axis in 0..<3 {
            for direction in [-1, 1] {
                let reach = direction < 0 ? upper[axis] - 1 : -lower[axis]
                guard reach > 0 else { continue }
                var neighbor = SIMD3<Int>.zero
                neighbor[axis] = direction
                var floor = SIMD3<Double>.zero
                var ceiling = SIMD3<Double>(repeating: 1)
                if direction < 0 { ceiling[axis] = reach } else { floor[axis] = 1 - reach }
                overhangs.append(Overhang(neighbor: neighbor, extent: Box(lower: floor, upper: ceiling)))
            }
        }
        return Profiles(blocks: resource.blocks, shapes: shapes, overhangs: overhangs)
    }

    package static func overhangs() throws -> [Overhang] { try profiles.get().overhangs }

    package static func shape(for state: BlockState, dataVersion: Int) throws -> Shape {
        let profiles = try profiles.get()
        guard let rule = profiles.blocks[dataVersion]?[state.name] else { return .unknown }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard let definition = schema.definitions?[state.name], schema.restriction(state) == nil else { return .unknown }
        let index: Int
        if rule.variants.isEmpty {
            index = rule.base
        } else {
            let properties = definition.defaults.merging(state.properties, uniquingKeysWith: { _, saved in saved })
            let key = properties.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            index = rule.variants[key] ?? rule.base
        }
        return index < 0 ? .needsContext : profiles.shapes[index]
    }
}
