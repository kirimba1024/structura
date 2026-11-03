import SwiftUI

package struct ContentSizedScrollView<Content: View>: View {
    package let maximumHeight: CGFloat?
    private let content: Content
    private let position: Binding<ScrollPosition>?
    @State private var contentHeight: CGFloat = .infinity

    package var body: some View {
        let height = maximumHeight.map { min(max(1, $0), max(1, contentHeight)) }
        Group {
            if let position { scrolling.scrollPosition(position) } else { scrolling }
        }.frame(minHeight: height.map { _ in 1 }, idealHeight: height, maxHeight: height)
    }

    private var scrolling: some View {
        ScrollView {
            content.background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in contentHeight = height }
                }
            }
        }
    }

    package init(maximumHeight: CGFloat? = nil, position: Binding<ScrollPosition>? = nil, @ViewBuilder content: () -> Content) {
        self.maximumHeight = maximumHeight
        self.position = position
        self.content = content()
    }
}
