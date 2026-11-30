import SwiftUI

package struct HUDSurface: ViewModifier {
    package static let radius = Appearance.cornerRadius + Appearance.grid
    package static let fill = Color.black.opacity(0.36)
    package init() {}

    package func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        content.background { shape.fill(Self.fill) }
            .clipShape(shape)
    }
}
