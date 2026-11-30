import Assets
import Foundation
import Voxel
import WorldModel
import simd

struct SpawnerGeometry {
    let quads: [ObjectQuad]
    let approximate: Set<String>
    let issues: Set<String>

    static func build(_ data: NBT, dataVersion: Int, library: ObjectModels, materials: MaterialLibrary?, check: @Sendable () throws -> Void) throws -> Self {
        try check()
        guard let saved = data["SpawnData"]?["entity"], case .compound(var fields) = saved,
            let id = fields["id"]?.text, !id.isEmpty
        else {
            return Self(quads: [], approximate: [], issues: ["Saved SpawnData.entity is missing or invalid. Its data is kept."])
        }
        fields["Pos"] = .list(type: 6, [.double(0), .double(0), .double(0)])
        fields["Rotation"] = .list(type: 5, [.float(0), .float(0)])
        let entity = WorldEntity(id: id, position: .zero, yaw: 0, data: .compound(fields))
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: dataVersion, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let packet: TerrainPacket
        do { packet = try ObjectMesher(library: library, materials: materials).attach(to: empty, column: column, check: check) } catch let error as WorldError {
            return Self(quads: [], approximate: [], issues: ["Cannot preview \(id): \(error.localizedDescription). Its data is kept."])
        }
        guard packet.objects.allSatisfy(\.valid) else {
            return Self(quads: [], approximate: packet.approximateStates, issues: ["Invalid model for \(id). Its data is kept."])
        }
        guard !packet.objects.isEmpty else {
            return Self(quads: [], approximate: packet.approximateStates, issues: packet.issues.union(["No static model for \(id). Its data is kept."]))
        }
        let bounds = EntityBounds.box(entity)
        let size = bounds.map { SIMD3<Float>($0.upper - $0.lower) } ?? .zero
        let scale: Float = 0.53125 / max(1, max(size.x, size.y))
        let tilt = simd_quatf(angle: -.pi / 6, axis: SIMD3(1, 0, 0))
        let quads = try packet.objects.map { quad in
            try check()
            let points = quad.points.map { tilt.act(SIMD3($0.x, $0.y, $0.z) * scale) + SIMD3<Float>(0.5, 0.2, 0.5) }
            return quad.reshaped(points).billboard(0).creature(false)
        }
        return Self(quads: quads, approximate: packet.approximateStates, issues: packet.issues)
    }
}
