import AppKit
import CoreFoundation
import Document
import Editing
import PixelUI
import SwiftUI
import Voxel

@MainActor enum SelectionActionMenu {
    static func make(in session: DocumentSession, context: SelectionActionsContext) -> NSMenu {
        let menu = NSMenu(title: "Selection actions")
        guard let editing = session.editing else { return menu }
        let commands = SelectionActions(editing: editing, session: session, contextual: true)

        func available() -> Bool {
            session.editing === editing && session.currentSelectionActions?.id == context.id && session.selectionActionsTarget == context.target
                && !session.closing
                && session.openingStage == nil && session.sheet == nil && !session.exit.busy
        }

        func add(_ id: String, _ title: String, reason: @escaping () -> String? = { nil }, closes: Bool = true, action: @escaping () -> Void) {
            let item = CommandMenuItem(
                title: title, key: "",
                availability: {
                    guard available() else { return (false, "The selected object changed; reopen the menu") }
                    let reason = reason()
                    return (reason == nil, reason)
                },
                action: {
                    guard available(), reason() == nil else { return }
                    if closes { session.closeSelectionActions() }
                    action()
                })
            item.identifier = .init(id)
            item.isEnabled = available() && reason() == nil
            item.toolTip = reason()
            menu.addItem(item)
        }

        func add(_ action: SelectionActions.Action) {
            let command = commands.command(action)
            let title = command.title.components(separatedBy: " · ").first ?? command.title
            let opens = [SelectionActions.Action.selection, .extrude, .fill, .inventory, .nbt, .exportStructure, .exportModel].contains(action)
            add(String(describing: action), title + (opens ? "…" : ""), reason: { commands.command(action).disabledReason }) {
                commands.command(action).perform()
            }
        }

        if editing.selectedEntity != nil || editing.selectedGroup != nil || session.scenePlayer.selected != nil {
            add("position", editing.selectedGroup == nil ? "Position and rotation…" : "Group position…", closes: false) {
                var controls = context
                controls.showsTransform = true
                session.selectionActions = controls
            }
        }
        if editing.selectedGroup != nil {
            add("frame", "Frame entity group") { session.frameSelection() }
            menu.addItem(.separator())
            add("delete", "Delete selected entities", reason: { EditorCommand.delete.disabledReason(in: session) }) {
                EditorCommand.delete.perform(in: session)
            }
            add("deselect", "Deselect entity group", reason: { editing.preview == nil ? nil : "Apply or cancel the current preview first" }) {
                session.clearSelection()
            }
        } else if session.scenePlayer.selected != nil {
            add("frame", "Frame player") { session.frameSelection() }
            menu.addItem(.separator())
            add("properties", "Player properties…") { session.editSelectedPlayer() }
            add("inventory", "Player inventory…") { session.editSelectedPlayer(tab: .inventory) }
        } else {
            for action in [SelectionActions.Action.move, .duplicate, .copy, .copyTrimmed, .sample, .isolate, .frame] where commands.actions.contains(action) {
                add(action)
            }
            menu.addItem(.separator())
            for action in [SelectionActions.Action.fill, .selection, .extrude, .inventory] where commands.actions.contains(action) { add(action) }
            for page in InspectorPage.available(in: session, editing: editing).filter(\.isOperation) {
                add(
                    "inspector." + page.title, page.title + "…",
                    reason: {
                        session.canChangeEditorMode ? nil : "Finish the current operation first"
                    }
                ) { session.openSelectionInspector(page) }
            }
            let region = editing.selectedEntity == nil && (editing.selection?.volume ?? 0) > 1
            add(
                "properties", region ? "Properties of block at A…" : "Properties and data…",
                reason: {
                    WorkspaceCommand.editData.disabledReason(in: session)
                }
            ) { WorkspaceCommand.editData.perform(in: session) }
            if let entity = editing.selectedEntity, EntityEquipmentEditing.supports(entity.data) {
                add("equipment", "Equipment…", reason: { WorkspaceCommand.editEntities.disabledReason(in: session) }) {
                    session.openDataEditor(entities: true, tab: .inventory)
                }
            }
            if region {
                add("entities", "Entities in selection…", reason: { WorkspaceCommand.editEntities.disabledReason(in: session) }) {
                    WorkspaceCommand.editEntities.perform(in: session)
                }
            }
            add(.nbt)
            menu.addItem(.separator())
            for action in [SelectionActions.Action.exportStructure, .exportModel, .delete] { add(action) }
        }
        return menu
    }
}

struct SelectionMenuPresenter: NSViewRepresentable {
    let session: DocumentSession
    let context: SelectionActionsContext

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SelectionMenuAnchor {
        let anchor = SelectionMenuAnchor()
        updateNSView(anchor, context: context)
        return anchor
    }

    func updateNSView(_ anchor: SelectionMenuAnchor, context: Context) {
        let coordinator = context.coordinator
        let request = self.context
        anchor.present = { [weak coordinator, weak anchor] in
            guard let coordinator, let anchor else { return }
            coordinator.present(in: anchor, session: session, context: request)
        }
        anchor.present?()
    }

    static func dismantleNSView(_ anchor: SelectionMenuAnchor, coordinator: Coordinator) {
        anchor.present = nil
        coordinator.cancel()
    }

    @MainActor final class Coordinator {
        private var scheduled: UUID?
        private var shown: UUID?
        private var presentation: CFRunLoopObserver?
        private var menu: NSMenu?

        func present(in anchor: NSView, session: DocumentSession, context: SelectionActionsContext) {
            guard scheduled != context.id, shown != context.id else { return }
            if let presentation { CFRunLoopObserverInvalidate(presentation) }
            scheduled = context.id
            presentation = afterWorkspaceLayout { [weak self, weak anchor] in
                guard let self, let anchor, scheduled == context.id else { return }
                presentation = nil
                scheduled = nil
                guard anchor.window?.isVisible == true, session.currentSelectionActions?.id == context.id,
                    session.currentSelectionActions?.showsTransform == false
                else { return }
                let menu = SelectionActionMenu.make(in: session, context: context)
                self.menu = menu
                shown = context.id
                let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode == 34, event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty {
                        if !event.isARepeat { menu.cancelTrackingWithoutAnimation() }
                        return nil
                    }
                    return event
                }
                menu.popUp(positioning: nil, at: .zero, in: anchor)
                if let monitor { NSEvent.removeMonitor(monitor) }
                self.menu = nil
                if session.currentSelectionActions?.id == context.id, session.currentSelectionActions?.showsTransform == false {
                    session.closeSelectionActions()
                }
            }
        }

        func cancel() {
            if let presentation { CFRunLoopObserverInvalidate(presentation) }
            presentation = nil
            scheduled = nil
            menu?.cancelTrackingWithoutAnimation()
            menu = nil
        }
    }
}

final class SelectionMenuAnchor: NSView {
    var present: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        present?()
    }
}
