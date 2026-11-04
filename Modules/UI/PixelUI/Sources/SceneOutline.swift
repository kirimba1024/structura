import SwiftUI

package struct SceneOutline: ViewModifier {
    package init() {}

    package func body(content: Content) -> some View {
        content.shadow(color: .black, radius: 0, x: -1, y: -1).shadow(color: .black, radius: 0, x: 1, y: 1)
            .shadow(color: .black, radius: 0, x: 1, y: -1).shadow(color: .black, radius: 0, x: -1, y: 1)
    }
}
