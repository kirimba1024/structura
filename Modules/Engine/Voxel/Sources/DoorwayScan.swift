import WorldModel

struct DoorwayScan {
    private let indices: [UInt32]
    private let occupied: [Bool]
    private let directions: [BlockDirection?]
    private let size: SIMD3<Int>
    private var cursor = 0

    init(_ value: BlockClipboard, occupied: [Bool]) {
        indices = value.indices
        self.occupied = occupied
        size = value.size
        directions = value.palette.map { state in
            guard state.name.hasSuffix("_door"), state.properties["half"] == "lower",
                let direction = BlockDirection(rawValue: state.properties["facing"] ?? ""), direction.quarterTurnsFromNorth != nil
            else { return nil }
            return direction
        }
    }

    @inline(__always) mutating func next(check: @Sendable () throws -> Void) rethrows -> Doorway? {
        while cursor < indices.count {
            if cursor & 4095 == 0 { try check() }
            let end = min((cursor | 4095) + 1, indices.count)
            for index in cursor..<end {
                guard occupied[index], let facing = directions[Int(indices[index])] else { continue }
                cursor = index + 1
                return Doorway(position: PlacementAnalysis.position(index, size: size), paletteIndex: indices[index], facing: facing)
            }
            cursor = end
        }
        return nil
    }
}

struct Doorway {
    let position: BlockPosition
    let paletteIndex: UInt32
    let facing: BlockDirection
    var approaches: DoorApproaches { DoorApproaches(origin: position, step: facing.vector) }
}

struct DoorApproaches: Sequence {
    private static let depth = 2
    private static let height = 2
    let origin: BlockPosition
    let step: SIMD3<Int>

    struct Iterator: IteratorProtocol {
        let origin: BlockPosition
        let step: SIMD3<Int>
        var cursor = 0

        @inline(__always) mutating func next() -> BlockPosition? {
            guard cursor < 2 * DoorApproaches.depth * DoorApproaches.height else { return nil }
            let sign = cursor < DoorApproaches.depth * DoorApproaches.height ? -1 : 1
            let distance = cursor / DoorApproaches.height % DoorApproaches.depth + 1
            let y = cursor % DoorApproaches.height
            cursor += 1
            return BlockPosition(x: origin.x + step.x * sign * distance, y: origin.y + y, z: origin.z + step.z * sign * distance)
        }
    }

    @inline(__always) func makeIterator() -> Iterator { Iterator(origin: origin, step: step) }
}
