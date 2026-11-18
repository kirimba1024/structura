import PixelUI
import SwiftUI

package struct ReferenceFactRow<Value: View>: View {
    let title: String
    private let value: Value

    package init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    package var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).foregroundStyle(Appearance.secondaryInk).fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                value.fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(Appearance.note).textSelection(.enabled).accessibilityElement(children: .combine)
    }
}
