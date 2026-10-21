import Minecraft

package enum SectionHalo {
    package static let border = 1
    package static let side = ChunkLayout.side + border * 2
    package static let layer = side * side
    package static let cells = layer * side
    package static let strides = [1, layer, side]
    package static let neighbors = [-1, 1, -layer, layer, -side, side]
}
