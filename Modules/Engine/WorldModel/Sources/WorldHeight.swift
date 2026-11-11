import Foundation

package struct WorldHeight: Sendable, Equatable {
    package let minimum: Int
    package let height: Int
    package var maximum: Int { minimum + height }
    package static let overworld = WorldHeight(minimum: -64, height: 384)
    package init(minimum: Int, height: Int) {
        self.minimum = minimum
        self.height = height
    }
}
