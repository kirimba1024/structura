import Assets
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package struct SceneObjects: Sendable {
    package static let faceLimit = 4096
    package let origin: BlockPosition
    package let quads: [ObjectQuad]

    package func validate() throws {
        guard !quads.isEmpty else { throw WorldError.invalid("The player model has no renderable faces") }
        guard quads.allSatisfy({ $0.billboardIndex == 0 }) else { throw WorldError.invalid("Scene objects require fixed geometry") }
        guard quads.count <= Self.faceLimit else {
            throw WorldError.invalid("The player model has \(quads.count.formatted()) faces; the scene supports up to \(Self.faceLimit.formatted())")
        }
    }

    package static func build(_ entities: [WorldEntity], materials: MaterialLibrary) throws -> Self? {
        guard let models = materials.objects, let first = entities.first, let point = try? EntityTree.block(first.data) else { return nil }
        let origin = BlockPosition(x: point.column.x * 16, y: 0, z: point.column.z * 16)
        var quads: [ObjectQuad] = []
        for entity in entities.prefix(16) {
            try Task.checkCancellation()
            let address = try EntityTree.block(entity.data).column
            let column = ChunkColumn(
                address: address, dataVersion: MinecraftTarget.dataVersion, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let packet = try ObjectMesher(library: models, materials: materials).attach(
                to: TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: []),
                column: column)
            let offset = SIMD3<Float>(Float(address.x * 16 - origin.x), 0, Float(address.z * 16 - origin.z))
            quads += packet.objects.map { $0.translated(offset).billboard(0) }
        }
        return Self(origin: origin, quads: quads)
    }
    package init(origin: BlockPosition, quads: [ObjectQuad]) {
        self.origin = origin
        self.quads = quads
    }
}
