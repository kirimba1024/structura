import AppKit
import Assets
import DataUI
import Editing
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct ObjectIdentityHeader: View {
    let identity: SelectionIdentity
    var source: String? = nil
    var compact = false
    var showsSource = false
    var identifier: String? = nil
    var materials: MaterialLibrary? = nil
    var entity: WorldEntity? = nil
    var activate: ((Bool) -> Void)? = nil
    var unavailable: String? = nil
    var activationDetail: String? = nil
    private var symbol: String {
        switch identity.kind {
        case "Entity", "Creature": "pawprint"
        case "Player": "person"
        case "Dropped item": "structura.items"
        case "Effect": "sparkles"
        case "World region", "Structure region": "selection.pin.in.out"
        default: "cube"
        }
    }

    var body: some View {
        if let activate {
            let hint =
                identity.help + (source.map { "\nSource: " + $0 } ?? "") + "\n"
                + (unavailable ?? activationDetail ?? "Click to select this instance. Double-click to frame it in its source document.")
            content.accessibilityHidden(true)
                .overlay { InstanceIdentityInput(name: identity.title, hint: hint, activate: activate) }
                .hoverHint(hint)
        } else {
            content.hoverHint(identity.help + (source.map { "\nSource: " + $0 } ?? "") + (unavailable.map { "\n" + $0 } ?? ""))
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var content: some View {
        if compact {
            let visibleSource = showsSource ? source : nil
            let itemKind = identity.kind == "Dropped item" && visibleSource == nil ? identity.kind : nil
            HStack(spacing: Appearance.grid * 2) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(identity.title).font(Appearance.body).lineLimit(1).truncationMode(.tail)
                    if let visibleSource {
                        Text(visibleSource).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).truncationMode(.middle)
                    } else if let itemKind {
                        Text(itemKind).font(Appearance.note).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: itemKind != nil || visibleSource != nil ? Appearance.controlHeight + 14 : Appearance.controlHeight)
        } else {
            HStack(spacing: 8) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(identity.title).font(Appearance.body).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(identity.kind).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    }
                    if let source {
                        Text("Source: " + source).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    }
                }
            }
            .frame(height: source == nil ? Appearance.controlHeight : Appearance.controlHeight + 20, alignment: .top).padding(.horizontal, 8).padding(.top, 4)
        }
    }

    private var icon: some View {
        Group {
            if let identifier { ResourceIcon(identifier, kind: resourceKind, materials: materials, entity: entity) } else { ActionIcon(symbol) }
        }.frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
    }

    private var resourceKind: String {
        switch identity.kind {
        case "Block", "Block template", "Corner A block": "block"
        case "Dropped item", "Item template": "item"
        case "Player": "player"
        default: "entity"
        }
    }
}

private struct InstanceIdentityInput: NSViewRepresentable {
    let name: String
    let hint: String
    let activate: (Bool) -> Void

    func makeNSView(context: Context) -> InstanceIdentityControl { InstanceIdentityControl() }
    func updateNSView(_ view: InstanceIdentityControl, context: Context) {
        view.activate = activate
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(name)
        view.setAccessibilityHelp(hint)
        view.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(
                name: "Frame instance",
                handler: { [weak view] in
                    view?.activate(true)
                    return view != nil
                })
        ])
    }
}

final class InstanceIdentityControl: NSControl {
    var activate: (Bool) -> Void = { _ in }
    private var pressed = false
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        pressed = true
        window?.makeFirstResponder(self)
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        activate(event.clickCount > 1)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 { if !event.isARepeat { activate(false) } } else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool {
        activate(false)
        return true
    }
}

extension DocumentSession {
    var selectionIdentity: SelectionIdentity? {
        if let player = scenePlayer.selected {
            return SelectionIdentity(
                title: player.name, kind: "Player",
                detail: "A saved player profile. Inspect inventory, equipment and position; Save player writes this profile.")
        }
        guard let editing else { return nil }
        if let selected = editing.selectionIdentity { return selected }
        if let source = editing.structure {
            let size = editing.documentBounds?.dimensions ?? source.bounds.dimensions
            return SelectionIdentity(
                title: source.file.lastPathComponent, kind: "Structure",
                detail: "\(size.x) × \(size.y) × \(size.z) blocks. Select an object to inspect it, or choose Paint to build.")
        }
        return nil
    }
}
