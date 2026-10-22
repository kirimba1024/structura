import PixelUI
import Meshing
import SwiftUI

struct SaveRestrictionNotice: View {
    let message: String
    var export: (() -> Void)? = nil
    var canExport = false
    var showsMessage = false
    @State private var detailsShown = false

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                Text(showsMessage ? "Save needs attention" : "Saving unavailable").font(Appearance.note).lineLimit(1)
                Button { detailsShown.toggle() } label: { Image(systemName: "info.circle") }.frame(width: 28).hoverHint(message).accessibilityLabel("Why saving is unavailable")
                    .hintPopover(isPresented: $detailsShown) { ScrollView { Text(message).font(Appearance.note).padding(12) }.frame(width: 320,height: 160).background(Appearance.paper) }
                if let export {
                    Button(action: export) {
                        if showsMessage { Label("Export…",systemImage: "square.and.arrow.up") }
                        else { Image(systemName: "square.and.arrow.up") }
                    }.frame(width: showsMessage ? nil : 28,height: 28).disabled(!canExport).hoverHint("Export selection…").accessibilityLabel("Export selection")
                }
            }.frame(height: Appearance.controlHeight)
            if showsMessage {
                Text(message).font(Appearance.note).lineLimit(3).frame(height: 44,alignment: .topLeading).textSelection(.enabled)
            }
        }.padding(.horizontal,8).padding(.vertical,showsMessage ? 8 : 0).frame(width: showsMessage ? 360 : nil,alignment: .leading)
            .fixedSize(horizontal: !showsMessage,vertical: true).foregroundStyle(Appearance.ink).background(Appearance.highlight)
    }
}
