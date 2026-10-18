import PixelUI
import Meshing
import SwiftUI

struct SaveRestrictionNotice: View {
    let message: String
    var export: (() -> Void)? = nil
    var canExport = false
    @State private var detailsShown = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text("Saving unavailable").font(Appearance.note).lineLimit(1)
            Button { detailsShown.toggle() } label: { Image(systemName: "info.circle") }.frame(width: 28).hoverHint(message).accessibilityLabel("Why saving is unavailable")
                .hintPopover(isPresented: $detailsShown) { ScrollView { Text(message).font(Appearance.note).padding(12) }.frame(width: 320,height: 160).background(Appearance.paper) }
            if let export {
                Button(action: export) { Image(systemName: "square.and.arrow.up") }.frame(width: 28).disabled(!canExport).hoverHint("Export selection…").accessibilityLabel("Export selection")
            }
        }.padding(.horizontal,8).frame(height: Appearance.controlHeight).fixedSize(horizontal: true,vertical: false).foregroundStyle(Appearance.ink).background(Appearance.highlight)
    }
}
