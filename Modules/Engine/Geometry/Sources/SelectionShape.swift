import WorldModel
import Foundation

package enum SelectionShape: String, CaseIterable, Sendable {
    case box = "Box", hollow = "Hollow", shell = "Shell", walls = "Walls", interior = "Interior", frame = "Frame", ellipsoid = "Ellipsoid", cylinder = "Cylinder", floor = "Floor", ceiling = "Ceiling"
    package var usesThickness: Bool { [.hollow,.shell,.walls,.interior,.floor,.ceiling].contains(self) }

    package static func depth(_ p: BlockPosition,in selection: BlockSelection,horizontal: Bool = false) -> Int {
        let sides = [p.x-selection.lower.x,selection.upper.x-p.x,p.z-selection.lower.z,selection.upper.z-p.z]
        return horizontal ? sides.min()! : min(sides.min()!,p.y-selection.lower.y,selection.upper.y-p.y)
    }

    package func contains(_ p: BlockPosition,in selection: BlockSelection,thickness: Int = 1) -> Bool {
        guard selection.contains(p) else { return false }
        let layers = max(1,thickness)
        switch self {
        case .box,.hollow: return true
        case .shell: return Self.depth(p,in: selection) < layers
        case .walls: return Self.depth(p,in: selection,horizontal: true) < layers
        case .interior: return Self.depth(p,in: selection) >= layers
        case .floor: return p.y-selection.lower.y < layers
        case .ceiling: return selection.upper.y-p.y < layers
        case .frame:
            return [p.x == selection.lower.x || p.x == selection.upper.x,p.y == selection.lower.y || p.y == selection.upper.y,p.z == selection.lower.z || p.z == selection.upper.z].filter { $0 }.count >= 2
        case .cylinder:
            let size = selection.dimensions
            let x = Double(2*(p.x-selection.lower.x)+1-size.x)/Double(size.x)
            let z = Double(2*(p.z-selection.lower.z)+1-size.z)/Double(size.z)
            return x*x+z*z <= 1
        case .ellipsoid:
            let size = selection.dimensions
            let x = Double(2*(p.x-selection.lower.x)+1-size.x)/Double(size.x)
            let y = Double(2*(p.y-selection.lower.y)+1-size.y)/Double(size.y)
            let z = Double(2*(p.z-selection.lower.z)+1-size.z)/Double(size.z)
            return x*x+y*y+z*z <= 1
        }
    }
}

