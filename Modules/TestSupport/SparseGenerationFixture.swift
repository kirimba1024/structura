import Formats
import Voxel
import WorldModel

package struct SparseGenerationFixture {
    package let profile: GenerationProfile
    package let seed = 17
    package let selection = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 4, y: 1, z: 4))
    package let bounds = BlockSelection(.zero, .init(x: 8, y: 6, z: 8))
    package let target: BlockPosition
    package let material: BlockState
    package let source: BlockClipboard

    package init(_ generator: StructureGenerator) throws {
        var profile = GenerationProfile()
        profile.depth = 4
        profile.rim = 0
        profile.bulge = 0
        profile.soil = 1
        profile.clearance = 1
        self.profile = profile
        source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air, try BlockCatalog.resolve("gold_block")], indices: [1], objects: [])
        let layout = try StructureGeneration.prepare(source, profile: profile.applicable(to: generator))
        let result = try layout.build(generator, seed: seed)
        let origin = selection.lower + result.offset
        for (index, state) in result.patch.indices.enumerated() where state != BlockClipboard.omitted {
            let point = StructureGeneration.position(index, size: result.patch.size) + origin
            let block = result.patch.palette[Int(state)]
            guard bounds.contains(point), generator == .dome ? block.name == "minecraft:glass" : !block.isAir else { continue }
            target = point
            material = block
            return
        }
        throw WorldError.invalid("The generated surface does not intersect the test structure")
    }

    package func value(omittingTarget: Bool) throws -> BlockClipboard {
        let size = bounds.dimensions
        guard let center = BlockVolumeIndex.index(selection.lower, size: size), let affected = BlockVolumeIndex.index(target, size: size) else {
            throw WorldError.invalid("The test cells lie outside the structure")
        }
        var indices = [UInt32](repeating: 0, count: bounds.volume)
        indices[center] = 1
        if omittingTarget { indices[affected] = BlockClipboard.omitted }
        return BlockClipboard(dataVersion: source.dataVersion, size: size, palette: source.palette, indices: indices, objects: [])
    }
}
