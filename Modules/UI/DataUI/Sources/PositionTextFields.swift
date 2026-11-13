import PixelUI
import SwiftUI

package struct PositionTextFields: View {
    private let title: String
    private let values: (Int) -> Binding<String>
    private let detail: (Int) -> String

    package init(title: String, values: @escaping (Int) -> Binding<String>, detail: @escaping (Int) -> String) {
        self.title = title
        self.values = values
        self.detail = detail
    }

    package var body: some View {
        HStack(spacing: Appearance.grid) {
            ForEach(0..<3, id: \.self) { axis in
                TextField("", text: values(axis))
                    .modifier(PixelTextFieldAppearance(axis: axis, title: title, detail: detail(axis)))
            }
            Text("blocks").font(Appearance.note)
        }
    }
}
