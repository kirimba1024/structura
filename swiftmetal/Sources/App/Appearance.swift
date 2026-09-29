import SwiftUI

enum Appearance {
    static let grid: CGFloat = 4
    static let panelWidth: CGFloat = 344
    static let paper = Color(red: 0.94,green: 0.93,blue: 0.84)
    static let ink = Color(red: 0.13,green: 0.24,blue: 0.2)
    static let muted = Color(red: 0.13,green: 0.24,blue: 0.2).opacity(0.55)
    static let accent = Color(red: 0.26,green: 0.44,blue: 0.32)
    static let highlight = Color(red: 0.26,green: 0.44,blue: 0.32).opacity(0.2)
    static let body = Font.custom("Monocraft",size: 12)
    static let title = Font.custom("Monocraft",size: 18)
    static let note = Font.system(size: 11)

    static func font(_ size: CGFloat) -> Font { .custom("Monocraft",size: size) }
}

struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
}
