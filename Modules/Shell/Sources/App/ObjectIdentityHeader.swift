import Editing
import PixelUI
import SwiftUI

struct ObjectIdentityHeader: View {
    let identity: SelectionIdentity
    var source: String? = nil

    var body: some View {
        VStack(alignment: .leading,spacing: 2) {
            HStack(alignment: .firstTextBaseline,spacing: 4) {
                Text(identity.title).font(Appearance.body).lineLimit(1)
                Spacer(minLength: 0)
                Text(identity.kind).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
            }
            Text(identity.detail).font(Appearance.note).lineLimit(2).frame(maxWidth: .infinity,alignment: .topLeading)
            if let source {
                Text("Source: "+source).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).hoverHint(source)
            }
        }
        .frame(height: source == nil ? 56 : 76,alignment: .top).padding(.horizontal,8).padding(.top,4)
        .hoverHint(identity.help+(source.map { "\nSource: "+$0 } ?? ""))
        .accessibilityElement(children: .combine)
    }
}

extension DocumentSession {
    var selectionIdentity: SelectionIdentity? {
        if let player = scenePlayer.selected {
            return SelectionIdentity(title: player.name,kind: "Player",detail: "A saved player profile. Inspect inventory, equipment and position; Save player writes this profile.")
        }
        guard let editing else { return nil }
        if let selected = editing.selectionIdentity { return selected }
        if let source = editing.structure {
            let size = editing.documentBounds?.dimensions ?? source.bounds.dimensions
            return SelectionIdentity(title: source.file.lastPathComponent,kind: "Structure",detail: "\(size.x) × \(size.y) × \(size.z) blocks. Select an object to inspect it, or choose Paint to build.")
        }
        return nil
    }
}
