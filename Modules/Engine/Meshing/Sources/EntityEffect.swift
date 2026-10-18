import Voxel
import Formats
import WorldModel
import Foundation

package struct EntityEffect: Codable,Equatable,Sendable {
    package enum Kind: Int,Codable,Sendable { case cloud,lightning,firework }
    package let kind: Kind
    package let key: Data
    package let position: SIMD3<Double>
    package let radius: Float
    package let color: SIMD3<Float>
    package static let columnLimit = 64
    package static let frameLimit = 128

    package static func supports(_ identifier: String) -> Bool {
        ["minecraft:area_effect_cloud","minecraft:lightning_bolt","minecraft:firework_rocket"].contains(identifier)
    }

    package static func read(_ entity: WorldEntity) throws -> Self? {
        let kind: Kind
        switch entity.id {
        case "minecraft:area_effect_cloud": kind = .cloud
        case "minecraft:lightning_bolt": kind = .lightning
        case "minecraft:firework_rocket": kind = .firework
        default: return nil
        }
        let box = EntityBounds.box(entity)
        let radius = box.map { Float(min(16,max(0.1,($0.upper.x-$0.lower.x)/2))) } ?? 3
        let rgb = entity.data["Color"]?.integer ?? entity.data["color"]?.integer ?? 0x9955dd
        let color = SIMD3<Float>(Float(rgb >> 16 & 255),Float(rgb >> 8 & 255),Float(rgb & 255))/255
        return Self(kind: kind,key: try EntityTree.digest(EntityTree.renderNode(entity.data)),position: entity.position,radius: radius,color: color)
    }

    package var valid: Bool {
        key.count == 32 && radius.isFinite && radius >= 0.1 && radius <= 16 &&
        (0..<3).allSatisfy { position[$0].isFinite && abs(position[$0]) <= 30_000_064 && color[$0].isFinite && color[$0] >= 0 && color[$0] <= 1 }
    }

    package func translated(_ offset: SIMD3<Double>) -> Self {
        Self(kind: kind,key: key,position: position+offset,radius: radius,color: color)
    }
}
