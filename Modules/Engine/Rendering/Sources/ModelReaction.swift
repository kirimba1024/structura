import RenderStyle

package struct ModelReaction: Equatable, Sendable {
    package let flash: Float
    package init(progress: Float?) {
        guard let progress, progress.isFinite, progress >= 0, progress < 1 else {
            flash = 0
            return
        }
        flash = Float(255 - RenderHurtOriginalAlpha) / 255
    }
}
