import PixelUI
import Meshing
import SwiftUI

struct SaveRestrictionNotice: View {
    let message: String
    var export: (() -> Void)? = nil
    var canExport = false

    var body: some View {
        HStack(spacing: 12) {
            Text(message).font(Appearance.note).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading)
            if let export {
                Button("Export selection…",action: export).disabled(!canExport)
            }
        }.padding(.horizontal,12).frame(height: 48).foregroundStyle(Appearance.ink).background(Appearance.highlight)
    }
}
