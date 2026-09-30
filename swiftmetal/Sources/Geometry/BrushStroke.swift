import Foundation

enum PointerTool: String, CaseIterable {
    case select = "Select", paint = "Paint", erase = "Erase"
}

struct BrushStroke {
    let radius: Int
    let round: Bool
    private(set) var cells = Set<BlockPosition>()
    private(set) var last: BlockPosition?
    private(set) var bounds: BlockSelection?

    mutating func append(_ point: BlockPosition) throws {
        guard (0...16).contains(radius) else { throw WorldError.invalid("Brush radius must be 0…16") }
        let start = last ?? point
        let delta = SIMD3(point.x-start.x,point.y-start.y,point.z-start.z)
        let steps = max(1,abs(delta.x),abs(delta.y),abs(delta.z))
        guard steps <= 512 else { throw WorldError.invalid("The brush moved too far; finish this stroke first") }
        var additions = Set<BlockPosition>()
        for step in 0...steps {
            let center = SIMD3(start.x,start.y,start.z) &+ SIMD3(
                Int((Double(delta.x*step)/Double(steps)).rounded()),
                Int((Double(delta.y*step)/Double(steps)).rounded()),
                Int((Double(delta.z*step)/Double(steps)).rounded()))
            for y in -radius...radius { for z in -radius...radius { for x in -radius...radius {
                if round && x*x+y*y+z*z > radius*radius { continue }
                let p = BlockPosition(x: center.x+x,y: center.y+y,z: center.z+z)
                guard (-64..<320).contains(p.y) else { continue }
                additions.insert(p)
            } } }
        }
        guard let first = additions.first else { return }
        var low = bounds?.lower ?? first,high = bounds?.upper ?? first
        for p in additions {
            low = BlockPosition(x: min(low.x,p.x),y: min(low.y,p.y),z: min(low.z,p.z))
            high = BlockPosition(x: max(high.x,p.x),y: max(high.y,p.y),z: max(high.z,p.z))
        }
        let next = BlockSelection(low,high)
        try next.validateEdit()
        guard cells.count+additions.count <= 524_288 else { throw WorldError.invalid("Finish this stroke before painting more than 524,288 cells") }
        cells.formUnion(additions); bounds = next; last = point
    }
}

extension BlockClipboard {
    func extruded(axis: BlockAxis,distance: Int) throws -> Self {
        guard distance != 0,abs(distance) <= 128,size[axis.index] == 1 else {
            throw WorldError.invalid("Extrude requires a one-block-thick selection on the chosen axis and a distance of 1…128")
        }
        var dimensions = size; dimensions[axis.index] = abs(distance)+1
        let bounds = BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: dimensions.x-1,y: dimensions.y-1,z: dimensions.z-1))
        try bounds.validateEdit()
        var output = [UInt32](repeating: Self.omitted,count: dimensions.x*dimensions.y*dimensions.z)
        for y in 0..<dimensions.y { for z in 0..<dimensions.z { for x in 0..<dimensions.x {
            var original = SIMD3(x,y,z); original[axis.index] = 0
            let index = indices[original.x+original.z*size.x+original.y*size.x*size.z]
            if index != Self.omitted && !palette[Int(index)].isAir { output[x+z*dimensions.x+y*dimensions.x*dimensions.z] = index }
        } } }
        guard objects.isEmpty,entities?.isEmpty != false else { throw WorldError.invalid("Extrude geometry without block entities or creatures; use Repeat to duplicate objects") }
        return Self(dataVersion: dataVersion,size: dimensions,palette: palette,indices: output,objects: [])
    }

    func surfaceCells(in selection: BlockSelection,above: Bool = false) -> Set<BlockPosition> {
        var result = Set<BlockPosition>()
        for z in 0..<size.z { for x in 0..<size.x {
            for y in stride(from: size.y-1,through: 0,by: -1) {
                let p = BlockPosition(x: x,y: y,z: z)
                guard let state = state(p),!state.isAir else { continue }
                let top = above ? y+1 : y
                if top < size.y { result.insert(BlockPosition(x: selection.lower.x+x,y: selection.lower.y+top,z: selection.lower.z+z)) }
                break
            }
        } }
        return result
    }

    func exposedCells(in selection: BlockSelection,margin: SIMD3<Int>) -> Set<BlockPosition> {
        var result = Set<BlockPosition>()
        let steps = [SIMD3(1,0,0),SIMD3(-1,0,0),SIMD3(0,1,0),SIMD3(0,-1,0),SIMD3(0,0,1),SIMD3(0,0,-1)]
        func open(_ p: SIMD3<Int>) -> Bool {
            guard p.x >= 0,p.y >= 0,p.z >= 0,p.x < size.x,p.y < size.y,p.z < size.z else { return false }
            return state(BlockPosition(x: p.x,y: p.y,z: p.z))?.isAir ?? false
        }
        for p in selection.positions {
            let local = SIMD3(p.x,p.y,p.z) &- SIMD3(selection.lower.x,selection.lower.y,selection.lower.z) &+ margin
            guard let state = state(BlockPosition(x: local.x,y: local.y,z: local.z)),!state.isAir,steps.contains(where: { open(local &+ $0) }) else { continue }
            result.insert(p)
        }
        return result
    }
}

extension BlockSelection {
    var positions: [BlockPosition] {
        (lower.y...upper.y).flatMap { y in (lower.z...upper.z).flatMap { z in (lower.x...upper.x).map { BlockPosition(x: $0,y: y,z: z) } } }
    }
}
