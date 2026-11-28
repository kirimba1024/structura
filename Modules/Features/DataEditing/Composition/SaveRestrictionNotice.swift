import Meshing
import PixelUI
import SwiftUI

struct SaveRestrictionNotice: View {
    let message: String
    var export: (() -> Void)? = nil
    var canExport = false
    var showsMessage = false
    @State private var detailsShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ActionIcon("exclamationmark.triangle")
                Text(showsMessage ? "Save needs attention" : "Saving unavailable").font(Appearance.note).lineLimit(1)
                IconActionButton("info.circle", title: "Why saving is unavailable", detail: message) { detailsShown.toggle() }.frame(
                    width: Appearance.controlHeight
                )
                .hintPopover(isPresented: $detailsShown) {
                    ScrollView { Text(message).font(Appearance.note).padding(12) }.frame(width: 320, height: 160).background(Appearance.paper)
                }
                if let export {
                    IconActionButton(
                        CommandIcon.exportStructure.symbol, title: "Export selection",
                        detail: "Write the current selection to a separate structure file. The source world and its files stay unchanged.", enabled: canExport,
                        action: export
                    ).frame(width: Appearance.controlHeight)
                }
            }.frame(height: Appearance.controlHeight)
            if showsMessage {
                Text(message).font(Appearance.note).lineLimit(3).frame(height: 44, alignment: .topLeading).textSelection(.enabled)
            }
        }.padding(.horizontal, 8).padding(.vertical, showsMessage ? 8 : 0).frame(width: showsMessage ? 360 : nil, alignment: .leading)
            .fixedSize(horizontal: !showsMessage, vertical: true).foregroundStyle(Appearance.ink).background(Appearance.highlight)
    }
}
