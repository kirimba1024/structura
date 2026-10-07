import Foundation

struct WorldHeight: Sendable,Equatable {
    let minimum: Int
    let height: Int
    var maximum: Int { minimum+height }
    static let overworld = WorldHeight(minimum: -64,height: 384)
}
