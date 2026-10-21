import Editing
import DataUI
import Assets
import PixelUI
import SwiftUI

struct ObjectIdentityHeader: View {
    let identity: SelectionIdentity
    var source: String? = nil
    var compact = false
    var identifier: String? = nil
    var materials: MaterialLibrary? = nil
    @State private var preview = CatalogPreview()

    private var symbol: String {
        switch identity.kind {
        case "Entity", "Creature": "pawprint"
        case "Player": "person"
        case "Dropped item": "shippingbox"
        case "Effect": "sparkles"
        case "World region", "Structure region": "selection.pin.in.out"
        default: "cube"
        }
    }

    var body: some View {
        if compact {
            HStack(spacing: Appearance.grid*2) {
                Group {
                    if let image = preview.frames.first { CatalogThumbnail(image: image,name: identity.title) }
                    else { Image(systemName: symbol) }
                }.frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
                Text(identity.title).font(Appearance.body).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity,alignment: .leading)
            }.frame(height: Appearance.controlHeight).hoverHint(identity.help)
                .accessibilityElement(children: .combine)
                .task(id: (identifier ?? "") + (materials?.fingerprint.base64EncodedString() ?? "")) {
                    await preview.load(identifier,kind: identity.kind == "Block" ? "block" : identity.kind == "Dropped item" ? "item" : "entity",materials: materials,motion: false)
                }
        } else {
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
