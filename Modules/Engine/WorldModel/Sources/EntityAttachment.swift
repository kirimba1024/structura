import Foundation
import simd

package struct EntityAttachment: Sendable {
    package enum Kind: Equatable, Sendable { case painting, frame, knot }
    package let kind: Kind
    package let anchor: BlockPosition?
    package let direction: BlockDirection
    private let key: String
    private let horizontal: Bool
    private static let horizontalDirections: [BlockDirection] = [.south, .west, .north, .east]
    private static let directions: [BlockDirection] = [.down, .up, .north, .south, .west, .east]

    package static func kind(for id: String) -> Kind? {
        switch id {
        case "minecraft:painting": .painting
        case "minecraft:item_frame", "minecraft:glow_item_frame": .frame
        case "minecraft:leash_knot": .knot
        default: nil
        }
    }

    package static func read(_ node: NBT, dataVersion: Int? = nil, identifier: String? = nil) throws -> Self? {
        guard let kind = kind(for: identifier ?? node["id"]?.text ?? "") else { return nil }
        let keys = kind == .painting ? ["facing", "Facing", "Direction"] : ["Facing", "facing", "Direction"]
        let key = keys.first { node[$0] != nil } ?? keys[0]
        let horizontal = kind == .painting && key != "Facing"
        let names = horizontal ? horizontalDirections : directions
        let direction: BlockDirection
        if kind == .knot {
            direction = .south
        } else if let value = node[key] {
            if let text = value.text, let found = BlockDirection(rawValue: text), names.contains(found) {
                direction = found
            } else if let number = value.integer, names.indices.contains(number) {
                direction = names[number]
            } else {
                throw WorldError.invalid("Invalid entity facing: " + key)
            }
        } else {
            direction = kind == .frame ? .down : .south
        }
        guard kind != .painting || direction != .up && direction != .down else { throw WorldError.invalid("Paintings attach to walls") }
        return Self(
            kind: kind, anchor: try ObjectAnchors.ownPosition(in: node, dataVersion: dataVersion), direction: direction, key: key, horizontal: horizontal)
    }

    package var axes: Set<BlockAxis> { kind == .frame ? BlockAxis.all : kind == .painting ? [.y] : [] }
    package func direction(yaw: Double, pitch: Double) -> BlockDirection {
        if kind == .frame, abs(pitch) >= 45 { return pitch < 0 ? .up : .down }
        let index = Int(floor(yaw.truncatingRemainder(dividingBy: 360) / 90 + 0.5))
        return Self.horizontalDirections[(index % 4 + 4) % 4]
    }
    package var angles: SIMD2<Double> {
        switch direction {
        case .south: SIMD2(0, 0)
        case .west: SIMD2(90, 0)
        case .north: SIMD2(180, 0)
        case .east: SIMD2(-90, 0)
        case .up: SIMD2(0, -90)
        case .down: SIMD2(0, 90)
        }
    }

    package func position(fallback: SIMD3<Double>, pixels: SIMD2<Int>? = nil) -> SIMD3<Double> {
        guard let anchor else { return fallback }
        if kind == .knot { return anchor.vector + SIMD3(0.5, 0.375, 0.5) }
        guard kind != .painting || pixels != nil else { return fallback }
        let parity = pixels.map { SIMD2($0.x % 32 == 0 ? 0.5 : 0, $0.y % 32 == 0 ? 0.5 : 0) } ?? .zero
        return anchor.vector + offset(painting: kind == .painting ? parity : .zero)
    }

    package func reanchored(
        _ node: NBT, center: SIMD3<Double>, source: Self, sourcePosition: SIMD3<Double>, dataVersion: Int? = nil
    ) throws -> NBT {
        guard kind == .painting, source.kind == .painting, let old = source.anchor, anchor != nil else {
            throw WorldError.invalid("A painting needs a known attachment anchor before transformation")
        }
        let delta = sourcePosition - old.vector - source.offset(painting: .zero)
        func half(_ value: Double) -> Double? { [0.0, 0.5].first { abs($0 - value) < 1e-7 } }
        guard let horizontal = half(simd_dot(delta, source.basis.right)), let vertical = half(simd_dot(delta, source.basis.up)),
            simd_length_squared(delta - source.basis.right * horizontal - source.basis.up * vertical) < 1e-14
        else { throw WorldError.invalid("Painting Pos and anchor do not define a native half-block center; resolve its variant and attachment first") }
        let point = center - offset(painting: SIMD2(horizontal, vertical))
        guard [point.x, point.y, point.z].allSatisfy({ $0.isFinite && abs($0 - $0.rounded()) < 1e-7 && $0 >= Double(Int32.min) && $0 <= Double(Int32.max) })
        else { throw WorldError.invalid("This transformation cannot preserve the painting attachment") }
        return try ObjectAnchors.settingOwnPosition(
            in: node, to: BlockPosition(x: Int(point.x.rounded()), y: Int(point.y.rounded()), z: Int(point.z.rounded())), dataVersion: dataVersion)
    }

    private func offset(painting parity: SIMD2<Double>) -> SIMD3<Double> {
        SIMD3(repeating: 0.5) - SIMD3<Double>(direction.vector) * 0.46875 + basis.right * parity.x + basis.up * parity.y
    }

    package var basis: (right: SIMD3<Double>, up: SIMD3<Double>) {
        if direction == .up { return (SIMD3(1, 0, 0), SIMD3(0, 0, -1)) }
        if direction == .down { return (SIMD3(1, 0, 0), SIMD3(0, 0, 1)) }
        return (SIMD3(Double(direction.vector.z), 0, Double(-direction.vector.x)), SIMD3(0, 1, 0))
    }

    package func replacingDirection(in node: NBT, with direction: BlockDirection) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity compound") }
        guard kind != .knot else { return node }
        let names = horizontal ? Self.horizontalDirections : Self.directions
        guard let index = names.firstIndex(of: direction), kind != .painting || direction != .up && direction != .down else {
            throw WorldError.invalid("This entity cannot face the transformed direction")
        }
        if fields[key]?.text != nil {
            fields[key] = .string(direction.rawValue)
        } else {
            fields[key] = try fields[key]?.replacingInteger(index) ?? .byte(Int8(index))
        }
        return .compound(fields)
    }

    package func transformed(_ node: NBT, vector: (SIMD3<Double>) -> SIMD3<Double>) throws -> NBT {
        guard kind != .knot else { return node }
        let normal = vector(SIMD3<Double>(direction.vector))
        guard let target = Self.directions.first(where: { simd_length_squared(SIMD3<Double>($0.vector) - normal) < 1e-8 }) else {
            throw WorldError.invalid("This entity needs a block-aligned facing")
        }
        var result = try replacingDirection(in: node, with: target)
        if kind == .frame, let changed = try Self.read(result) {
            let rotation = node["ItemRotation"]?.integer ?? 0
            let angle = Double(rotation % 8) * Double.pi / 4
            let forward = vector(basis.right * cos(angle) + basis.up * sin(angle))
            let basis = changed.basis
            let next = Int((atan2(simd_dot(forward, basis.up), simd_dot(forward, basis.right)) * 4 / Double.pi).rounded())
            if case .compound(var fields) = result {
                let value = (next % 8 + 8) % 8
                if value != 0 || fields["ItemRotation"] != nil {
                    fields["ItemRotation"] = try fields["ItemRotation"]?.replacingInteger(value) ?? .byte(Int8(value))
                }
                result = .compound(fields)
            }
        }
        return result
    }
}
