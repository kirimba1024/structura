import SwiftUI

package struct HUDSurface: ViewModifier {
    package static let radius = Appearance.cornerRadius + Appearance.grid
    package init() {}

    package func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        content.background {
            shape.fill(
                LinearGradient(
                    colors: [Color(white: 0.88).opacity(0.60), Color(white: 0.10).opacity(0.52)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(shape)
    }
}
