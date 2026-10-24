import Foundation

package struct ModelReaction: Equatable, Sendable {
    package let angle: Float
    package let flash: Float
    package init(progress: Float?) {
        guard let progress,progress.isFinite,progress > 0,progress < 1 else { angle = 0; flash = 0; return }
        let remaining = 1-progress
        angle = sin(pow(remaining,4)*Float.pi)*14*Float.pi/180
        flash = sin(progress*Float.pi)*0.65
    }
}
