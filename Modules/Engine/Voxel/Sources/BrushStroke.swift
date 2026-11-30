import Foundation
import WorldModel

package struct BrushStroke {
    package let settings: BrushSettings
    package let height: WorldHeight
    package var limit: BlockSelection?
    package var radius: Int { settings.radius }
    package var round: Bool { settings.shape == .sphere }
    package private(set) var cells = Set<BlockPosition>()
    package private(set) var first: BlockPosition?
    package private(set) var last: BlockPosition?
    package private(set) var bounds: BlockSelection?
    private let offsets: [SIMD3<Int>]

    package init(radius: Int, round: Bool) { self.init(settings: BrushSettings(radius: radius, shape: round ? .sphere : .box)) }
    package init(settings: BrushSettings, height: WorldHeight = .overworld) {
        self.settings = settings
        self.height = height
        offsets = settings.offsets
    }

    @discardableResult package mutating func append(_ point: BlockPosition, check: @Sendable () throws -> Void = {}) throws -> Set<BlockPosition> {
        try check()
        guard BrushSettings.widthRange.contains(settings.width) else { throw WorldError.invalid("Brush size must be 1…33 blocks") }
        guard CoordinateLimits.contains(point) else { throw WorldError.invalid("Keep the brush inside the supported world range") }
        guard point != last else { return [] }
        let start = last ?? point
        let delta = SIMD3(point.x - start.x, point.y - start.y, point.z - start.z)
        let steps = max(1, abs(delta.x), abs(delta.y), abs(delta.z))
        guard steps <= 512 else { throw WorldError.invalid("The brush moved too far; finish this stroke first") }
        var additions = Set<BlockPosition>()
        let footprint = steps > 2 ? Set(offsets) : nil
        var frontiers: [SIMD3<Int>: [SIMD3<Int>]] = [:]
        var previousCenter: SIMD3<Int>?
        for step in 0...steps {
            try check()
            let center =
                SIMD3(start.x, start.y, start.z)
                &+ SIMD3(
                    Int((Double(delta.x * step) / Double(steps)).rounded()),
                    Int((Double(delta.y * step) / Double(steps)).rounded()),
                    Int((Double(delta.z * step) / Double(steps)).rounded()))
            if let previousCenter, previousCenter == center { continue }
            let candidates: [SIMD3<Int>]
            if let previousCenter, let footprint {
                let movement = center &- previousCenter
                if let frontier = frontiers[movement] {
                    candidates = frontier
                } else {
                    let frontier = offsets.filter { !footprint.contains($0 &+ movement) }
                    frontiers[movement] = frontier
                    candidates = frontier
                }
            } else {
                candidates = offsets
            }
            previousCenter = center
            for offset in candidates {
                let cell = BlockPosition(x: center.x + offset.x, y: center.y + offset.y, z: center.z + offset.z)
                guard (height.minimum..<height.maximum).contains(cell.y) else { continue }
                guard limit?.contains(cell) ?? true else { continue }
                additions.insert(cell)
            }
        }
        additions.subtract(cells)
        guard let first = additions.first else {
            last = point
            return []
        }
        var low = bounds?.lower ?? first
        var high = bounds?.upper ?? first
        for cell in additions {
            low = BlockPosition(x: min(low.x, cell.x), y: min(low.y, cell.y), z: min(low.z, cell.z))
            high = BlockPosition(x: max(high.x, cell.x), y: max(high.y, cell.y), z: max(high.z, cell.z))
        }
        let next = BlockSelection(low, high)
        try next.validateEdit()
        guard cells.count + additions.count <= 524_288 else { throw WorldError.invalid("Finish this stroke before painting more than 524,288 cells") }
        cells.formUnion(additions)
        self.first = self.first ?? point
        bounds = next
        last = point
        return additions
    }
}

extension BlockClipboard {
    package func surfaceCells(in selection: BlockSelection, above: Bool = false, check: @Sendable () throws -> Void = {}) rethrows -> Set<BlockPosition> {
        try check()
        var result = Set<BlockPosition>()
        for z in 0..<size.z {
            for x in 0..<size.x {
                if (x + z * size.x) & 255 == 0 { try check() }
                for y in stride(from: size.y - 1, through: 0, by: -1) {
                    let p = BlockPosition(x: x, y: y, z: z)
                    guard let state = state(p), !state.isAir else { continue }
                    let top = above ? y + 1 : y
                    if !above || top < size.y && self.state(BlockPosition(x: x, y: top, z: z))?.isAir == true {
                        result.insert(selection.lower + SIMD3(x, top, z))
                    }
                    break
                }
            }
        }
        return result
    }

    package func exposedCells(in selection: BlockSelection, margin: SIMD3<Int>, check: @Sendable () throws -> Void = {}) rethrows -> Set<BlockPosition> {
        let origin = selection.lower - BlockPosition(x: margin.x, y: margin.y, z: margin.z)
        return try ExposedBlocks.cells(in: selection, check: check) { point in
            let local = point - origin
            guard BlockVolumeIndex.index(local, size: size) != nil else { return nil }
            return state(local)
        }
    }
}

package enum ExposedBlocks {
    package static func cells(
        in selection: BlockSelection, check: @Sendable () throws -> Void = {}, state: (BlockPosition) -> BlockState?
    ) rethrows -> Set<BlockPosition> {
        try check()
        var result = Set<BlockPosition>()
        let steps = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        let dimensions = selection.dimensions
        for i in 0..<selection.volume {
            if i & 4095 == 0 { try check() }
            let p = BlockPosition(
                x: selection.lower.x + i % dimensions.x, y: selection.lower.y + i / (dimensions.x * dimensions.z),
                z: selection.lower.z + i / dimensions.x % dimensions.z)
            guard let center = state(p), !center.isOmitted, !center.isAir, steps.contains(where: { state(p + $0)?.isAir == true }) else {
                continue
            }
            result.insert(p)
        }
        return result
    }
}
