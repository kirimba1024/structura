import Foundation
import WorldModel

package enum JavaBlockLight {
    package struct Properties: Equatable, Sendable {
        package let opacity: UInt8
        package let emission: UInt8
        private let faces: [SIMD4<UInt64>]

        fileprivate init(_ values: [Int], shapes: [SIMD4<UInt64>]) {
            opacity = UInt8(values[0])
            emission = UInt8(values[1])
            faces = values.dropFirst(2).map { shapes[$0] }
        }

        package func occludes(_ other: Self, towards direction: BlockDirection) -> Bool {
            faces[direction.faceIndex] | other.faces[direction.opposite.faceIndex] == SIMD4(repeating: .max)
        }

        package func transmitsAtLeast(as old: Self) -> Bool {
            opacity <= old.opacity && zip(faces, old.faces).allSatisfy { $0.0 & $0.1 == $0.0 }
        }
    }

    private struct Rule: Decodable, Sendable {
        let base: Int
        let variants: [String: Int]
    }

    private struct Input: Decodable {
        let blocks: [String: Rule]
        let shapes: [[UInt64]]
        let properties: [[Int]]
    }

    private struct Profile: Sendable {
        let blocks: [String: Rule]
        let properties: [Properties]
    }

    private static let profiles: Result<[Int: Profile], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaBlockLight.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified block lighting data are missing")
        }
        let inputs = try JSONDecoder().decode([String: Input].self, from: Inflater.decode(Data(contentsOf: file)))
        var result: [Int: Profile] = [:]
        for (key, input) in inputs {
            guard let version = Int(key), !input.blocks.isEmpty, !input.properties.isEmpty,
                input.shapes.allSatisfy({ $0.count == 4 }),
                input.properties.allSatisfy({
                    $0.count == 8 && (0...15).contains($0[0]) && (0...15).contains($0[1])
                        && $0.dropFirst(2).allSatisfy { input.shapes.indices.contains($0) }
                }),
                input.blocks.values.allSatisfy({ rule in
                    ([rule.base] + rule.variants.values).allSatisfy { $0 == -1 || input.properties.indices.contains($0) }
                })
            else { throw WorldError.invalid("Verified block lighting data are invalid") }
            let shapes = input.shapes.map { SIMD4<UInt64>($0) }
            result[version] = Profile(blocks: input.blocks, properties: input.properties.map { Properties($0, shapes: shapes) })
        }
        guard !result.isEmpty else { throw WorldError.invalid("Verified block lighting data are empty") }
        return result
    }

    package static func properties(_ block: BlockState, dataVersion: Int) throws -> Properties {
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard let definition = schema.definitions?[block.name], let profile = try profiles.get()[dataVersion],
            let rule = profile.blocks[block.name], schema.restriction(block) == nil
        else { throw WorldError.invalid("Local lighting needs known properties for \(block.name) in DataVersion \(dataVersion)") }
        let properties = definition.defaults.merging(block.properties, uniquingKeysWith: { _, explicit in explicit })
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        let index = rule.variants[key] ?? rule.base
        guard index >= 0 else { throw WorldError.invalid("Local lighting for \(block.name) needs additional block context") }
        return profile.properties[index]
    }
}
