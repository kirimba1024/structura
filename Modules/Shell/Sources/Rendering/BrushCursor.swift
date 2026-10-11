import WorldModel
struct BrushCursor: Sendable {
    let center: BlockPosition
    let settings: BrushSettings
    let erase: Bool
}
