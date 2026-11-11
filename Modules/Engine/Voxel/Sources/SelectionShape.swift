import Foundation
import WorldModel

package enum SelectionShape: String, CaseIterable, Sendable {
    case box = "Box"
    case hollow = "Hollow"
    case shell = "Shell"
    case walls = "Walls"
    case interior = "Interior"
    case frame = "Frame"
    case ellipsoid = "Ellipsoid"
    case cylinder = "Cylinder"
    case floor = "Floor"
    case ceiling = "Ceiling"
    package var usesThickness: Bool { [.hollow, .shell, .walls, .interior, .floor, .ceiling].contains(self) }

    package static func depth(_ p: BlockPosition, in selection: BlockSelection, horizontal: Bool = false) -> Int {
        let xDepth = min(p.x - selection.lower.x, selection.upper.x - p.x)
        let zDepth = min(p.z - selection.lower.z, selection.upper.z - p.z)
        let horizontalDepth = min(xDepth, zDepth)
        if horizontal { return horizontalDepth }
        let yDepth = min(p.y - selection.lower.y, selection.upper.y - p.y)
        return min(horizontalDepth, yDepth)
    }

    package func contains(_ p: BlockPosition, in selection: BlockSelection, thickness: Int = 1) -> Bool {
        guard selection.contains(p) else { return false }
        let layers = max(1, thickness)
        switch self {
        case .box, .hollow: return true
        case .shell: return Self.depth(p, in: selection) < layers
        case .walls: return Self.depth(p, in: selection, horizontal: true) < layers
        case .interior: return Self.depth(p, in: selection) >= layers
        case .floor: return p.y - selection.lower.y < layers
        case .ceiling: return selection.upper.y - p.y < layers
        case .frame:
            let onX = p.x == selection.lower.x || p.x == selection.upper.x
            let onY = p.y == selection.lower.y || p.y == selection.upper.y
            let onZ = p.z == selection.lower.z || p.z == selection.upper.z
            return onX && onY || onX && onZ || onY && onZ
        case .cylinder:
            let size = selection.dimensions
            let x = Double(2 * (p.x - selection.lower.x) + 1 - size.x) / Double(size.x)
            let z = Double(2 * (p.z - selection.lower.z) + 1 - size.z) / Double(size.z)
            return x * x + z * z <= 1
        case .ellipsoid:
            let size = selection.dimensions
            let x = Double(2 * (p.x - selection.lower.x) + 1 - size.x) / Double(size.x)
            let y = Double(2 * (p.y - selection.lower.y) + 1 - size.y) / Double(size.y)
            let z = Double(2 * (p.z - selection.lower.z) + 1 - size.z) / Double(size.z)
            return x * x + y * y + z * z <= 1
        }
    }
}
