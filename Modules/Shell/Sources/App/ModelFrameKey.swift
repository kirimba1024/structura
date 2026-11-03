import Foundation
import Rendering

struct ModelFrameKey: Equatable {
    enum Content: Equatable {
        case selection(Int)
        case target(UUID)
    }
    let renderer: ObjectIdentifier
    let content: Content
    let generation: UInt64

    init(renderer: MetalRenderer, content: Content, generation: UInt64) {
        self.renderer = ObjectIdentifier(renderer)
        self.content = content
        self.generation = generation
    }
}
