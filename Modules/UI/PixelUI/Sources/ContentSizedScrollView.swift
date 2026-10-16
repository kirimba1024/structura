import SwiftUI

package struct ContentSizedScrollView<Content: View>: View {
    package let maximumHeight: CGFloat?
    private let content: Content
    @State private var contentHeight: CGFloat = 1

    package var body: some View {
        ScrollView {
            content.background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in contentHeight = height }
                }
            }
        }.frame(height: maximumHeight.map { min(max(1, $0), max(1, contentHeight)) })
    }

    package init(maximumHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.maximumHeight = maximumHeight
        self.content = content()
    }
}
