package enum OrthographicProjection: String, CaseIterable, Codable, Sendable {
    case top = "Top"
    case bottom = "Bottom"
    case north = "North"
    case south = "South"
    case east = "East"
    case west = "West"
    package var title: String {
        switch self {
        case .top: "Top"
        case .bottom: "Bottom"
        case .north: "North"
        case .south: "South"
        case .east: "East"
        case .west: "West"
        }
    }
    package var depthAxis: Int { self == .top || self == .bottom ? 1 : self == .north || self == .south ? 2 : 0 }
    package var horizontalAxis: Int { depthAxis == 0 ? 2 : 0 }
    package var verticalAxis: Int { depthAxis == 1 ? 2 : 1 }
    package var reverseDepth: Bool { self == .top || self == .south || self == .east }
    package var reverseHorizontal: Bool { self == .south || self == .west }
    package var reverseVertical: Bool { depthAxis != 1 }
    package var viewLabel: String { title + " " + ["X", "Y", "Z"][depthAxis] + (reverseDepth ? "-" : "+") }
    package var face: Int {
        switch self {
        case .top: 3
        case .bottom: 2
        case .north: 4
        case .south: 5
        case .east: 1
        case .west: 0
        }
    }
}
