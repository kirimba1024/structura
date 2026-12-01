import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package final class EntityRayIntersection: Sendable {
    package let entity: WorldEntity
    package let distance: Double
    let shape: EntityShape?

    init(entity: WorldEntity, distance: Double, shape: EntityShape?) {
        self.entity = entity
        self.distance = distance
        self.shape = shape
    }
}

extension BlockRay {
    package func entityIntersection(in candidates: [WorldEntity], limit: Double) async throws -> EntityRayIntersection? {
        var nearest: EntityRayIntersection?
        for entity in candidates {
            try Task.checkCancellation()
            guard entityFilter?(entity) != false else { continue }
            guard (0..<3).allSatisfy({ entity.position[$0].isFinite && abs(entity.position[$0]) < WorldLimits.serializedMagnitudeExclusive }) else { continue }
            let point = BlockPosition(x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z)))
            guard bounds?.contains(point) ?? true else { continue }
            if let entityVisible {
                guard entityVisible(entity) else { continue }
            } else if visible?(point) == false {
                continue
            }
            let shape = try await entityShape?(entity)
            try Task.checkCancellation()
            let box = shape.map { (lower: $0.lower, upper: $0.upper) } ?? EntityBounds.box(entity)
            guard let box, let broad = distance(to: box.lower, box.upper), broad <= limit else { continue }
            let reach = shape?.intersection(origin: origin, direction: direction) ?? (shape == nil ? broad : nil)
            guard let reach, reach <= limit else { continue }
            if let previous = nearest {
                if reach > previous.distance { continue }
                if reach == previous.distance {
                    guard try Self.precedes(entity, previous.entity) else { continue }
                }
            }
            nearest = EntityRayIntersection(entity: entity, distance: reach, shape: shape)
        }
        return nearest
    }

    private static func precedes(_ a: WorldEntity, _ b: WorldEntity) throws -> Bool {
        let first = (a.id, a.position.x, a.position.y, a.position.z)
        let second = (b.id, b.position.x, b.position.y, b.position.z)
        if first != second { return first < second }
        let identityA = EntityIdentity(a.data)?.uuid.uuidString ?? ""
        let identityB = EntityIdentity(b.data)?.uuid.uuidString ?? ""
        if identityA != identityB { return identityA < identityB }
        if a.yaw != b.yaw { return a.yaw < b.yaw }
        if a.data == b.data { return false }
        return try SNBT.encode(a.data) < SNBT.encode(b.data)
    }
}
