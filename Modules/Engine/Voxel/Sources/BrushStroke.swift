import Foundation
import WorldModel

package enum PointerTool: String, CaseIterable {
    case select = "Select"
    case paint = "Paint"
    case erase = "Erase"
}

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
    package func extruded(axis: BlockAxis, distance: Int, check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        guard distance != 0, (-128...128).contains(distance), size[axis.index] == 1 else {
            throw WorldError.invalid("Extrude requires a one-block-thick selection on the chosen axis and a distance of 1…128")
        }
        guard objects.isEmpty, entities?.isEmpty != false else {
            throw WorldError.invalid("Extrude geometry without block entities or creatures; use Repeat to duplicate objects")
        }
        try validate()
        var dimensions = size
        dimensions[axis.index] = abs(distance) + 1
        let bounds = BlockSelection(BlockPosition.zero, BlockPosition(x: dimensions.x - 1, y: dimensions.y - 1, z: dimensions.z - 1))
        try bounds.validateEdit()
        var output = [UInt32](repeating: Self.omitted, count: dimensions.x * dimensions.y * dimensions.z)
        for y in 0..<dimensions.y {
            for z in 0..<dimensions.z {
                for x in 0..<dimensions.x {
                    let outputIndex = x + z * dimensions.x + y * dimensions.x * dimensions.z
                    if outputIndex & 4095 == 0 { try check() }
                    var original = SIMD3(x, y, z)
                    original[axis.index] = 0
                    let paletteIndex = indices[original.x + original.z * size.x + original.y * size.x * size.z]
                    guard paletteIndex != Self.omitted, !palette[Int(paletteIndex)].isAir else { continue }
                    output[outputIndex] = paletteIndex
                }
            }
        }
        return Self(dataVersion: dataVersion, size: dimensions, palette: palette, indices: output, objects: [])
    }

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
                    if top < size.y { result.insert(BlockPosition(x: selection.lower.x + x, y: selection.lower.y + top, z: selection.lower.z + z)) }
                    break
                }
            }
        }
        return result
    }

    package func exposedCells(in selection: BlockSelection, margin: SIMD3<Int>, check: @Sendable () throws -> Void = {}) rethrows -> Set<BlockPosition> {
        try check()
        var result = Set<BlockPosition>()
        let steps = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        func open(_ p: SIMD3<Int>) -> Bool {
            guard p.x >= 0, p.y >= 0, p.z >= 0, p.x < size.x, p.y < size.y, p.z < size.z else { return false }
            return state(BlockPosition(x: p.x, y: p.y, z: p.z))?.isAir ?? false
        }
        let dimensions = selection.dimensions
        for i in 0..<selection.volume {
            if i & 4095 == 0 { try check() }
            let p = BlockPosition(
                x: selection.lower.x + i % dimensions.x, y: selection.lower.y + i / (dimensions.x * dimensions.z),
                z: selection.lower.z + i / dimensions.x % dimensions.z)
            let local = SIMD3(p.x, p.y, p.z) &- SIMD3(selection.lower.x, selection.lower.y, selection.lower.z) &+ margin
            guard let state = state(BlockPosition(x: local.x, y: local.y, z: local.z)), !state.isAir, steps.contains(where: { open(local &+ $0) }) else {
                continue
            }
            result.insert(p)
        }
        return result
    }
}
