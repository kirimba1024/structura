import Formats
import Voxel
import WorldModel
import simd

extension BlockRay {
    package struct CollisionContact: Sendable {
        package let point: SIMD3<Double>
        package let normal: SIMD3<Int>

        package init(point: SIMD3<Double>, normal: SIMD3<Int>) {
            self.point = point
            self.normal = normal
        }
    }

    private struct CollisionColumns {
        enum Source {
            case column(ChunkColumn)
            case missing, incomplete
        }

        let read: @Sendable (ColumnAddress) async throws -> ChunkColumn?
        var sources: [ColumnAddress: Source] = [:]

        mutating func state(at point: BlockPosition, required: Bool) async throws -> (BlockState, Int)? {
            let address = point.column
            if sources[address] == nil {
                do {
                    if let column = try await read(address) {
                        sources[address] = column.isFullyGenerated ? .column(column) : .incomplete
                    } else {
                        sources[address] = .missing
                    }
                } catch WorldError.notGenerated {
                    sources[address] = .incomplete
                }
            }
            switch sources[address] {
            case .column(let column):
                let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
                return (state, column.dataVersion)
            case .incomplete where required: throw WorldError.notGenerated
            case .missing where required: throw UnavailableColumn(column: address)
            default: return nil
            }
        }
    }

    private struct ShapeKey: Hashable {
        let state: BlockState
        let dataVersion: Int
    }

    package func collisionContact(dataVersion: Int? = nil, read: @escaping @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws
        -> CollisionContact?
    {
        guard maximumDistance <= 4096, abs(origin.y) < 2048,
            var cells = VoxelRayTraversal(origin: origin, direction: direction, maximumDistance: maximumDistance)
        else { return nil }
        let along = simd_normalize(direction)
        let overhangs = try JavaBlockCollision.overhangs()
        var columns = CollisionColumns(read: read)
        var shapes: [ShapeKey: JavaBlockCollision.Shape] = [:]

        func shape(at point: BlockPosition, required: Bool) async throws -> JavaBlockCollision.Shape {
            guard let (state, columnVersion) = try await columns.state(at: point, required: required), state != .air, !state.isOmitted else { return .empty }
            let key = ShapeKey(state: state, dataVersion: dataVersion ?? columnVersion)
            let shape = try shapes[key] ?? JavaBlockCollision.shape(for: key.state, dataVersion: key.dataVersion)
            shapes[key] = shape
            if required {
                switch shape {
                case .unknown:
                    throw WorldError.invalid("No verified collision shape for \(state.name) in DataVersion \(key.dataVersion)")
                case .needsContext:
                    throw WorldError.invalid("The collision shape of \(state.name) needs additional block or entity context")
                default: break
                }
            }
            return shape
        }

        var current = cells.next()
        var enteredBounds = false
        while let cell = current {
            try Task.checkCancellation()
            current = cells.next()
            let block = cell.position
            guard bounds?.contains(block) != false else {
                if enteredBounds { break }
                continue
            }
            enteredBounds = true
            let end = current?.distance ?? maximumDistance
            let interval = cell.distance...end
            var closest: (distance: Double, normal: SIMD3<Int>)?
            if visible?(block) != false {
                closest = collisionEntrance(try await shape(at: block, required: true), at: block, in: interval, along: along)
            }
            for overhang in overhangs {
                guard cell.distance < (closest?.distance ?? .infinity) else { break }
                let neighbor = block + overhang.neighbor
                guard bounds?.contains(neighbor) != false, visible?(neighbor) != false,
                    let overlap = boxIntersection(lower: block.vector + overhang.extent.lower, upper: block.vector + overhang.extent.upper, along: along),
                    overlap.far > cell.distance, overlap.near < min(end, closest?.distance ?? .infinity),
                    case .boxes(let boxes) = try await shape(at: neighbor, required: false),
                    let hit = collisionEntrance(.boxes(boxes), at: neighbor, in: interval, along: along), hit.distance < (closest?.distance ?? .infinity)
                else { continue }
                closest = hit
            }
            if let closest { return CollisionContact(point: origin + along * closest.distance, normal: closest.normal) }
        }
        return nil
    }

    private func collisionEntrance(
        _ shape: JavaBlockCollision.Shape, at block: BlockPosition, in interval: ClosedRange<Double>, along: SIMD3<Double>
    ) -> (distance: Double, normal: SIMD3<Int>)? {
        let offset = block.vector
        func entrance(_ lower: SIMD3<Double>, _ upper: SIMD3<Double>) -> (Double, SIMD3<Int>)? {
            guard let hit = boxIntersection(lower: offset + lower, upper: offset + upper, along: along),
                hit.near >= interval.lowerBound - 1e-8, hit.near <= interval.upperBound + 1e-8, hit.far > max(hit.near, interval.lowerBound)
            else { return nil }
            return (max(interval.lowerBound, hit.near), hit.normal)
        }
        switch shape {
        case .cube: return entrance(.zero, SIMD3(repeating: 1))
        case .boxes(let boxes):
            return boxes.lazy.compactMap { entrance($0.lower, $0.upper) }.min { $0.0 < $1.0 }
        default: return nil
        }
    }
}
