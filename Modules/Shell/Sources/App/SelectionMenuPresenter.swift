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

        func add(
            _ id: String, _ title: String, icon: CommandIcon? = nil, hint: String? = nil, reason: @escaping () -> String? = { nil }, closes: Bool = true,
            action: @escaping () -> Void
        ) {
            let item = CommandMenuItem(
                title: title, key: "", hint: hint ?? title,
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
            item.image = icon?.menuImage()
            item.isEnabled = item.validateMenuItem(item)
            menu.addItem(item)
        }

        func add(_ action: SelectionActions.Action) {
            let command = commands.command(action)
            let title = command.title.components(separatedBy: " · ").first ?? command.title
            let opens = [SelectionActions.Action.selection, .extrude, .fill, .inventory, .nbt, .exportStructure, .exportModel].contains(action)
            add(
                String(describing: action), title + (opens ? "…" : ""), icon: CommandIcon(symbol: command.symbol),
                hint: command.title + "\n" + command.detail,
                reason: { commands.command(action).disabledReason }
            ) {
                commands.command(action).perform()
            }
        }

        func section(_ contents: () -> Void) {
            let count = menu.numberOfItems
            contents()
            if count > 0, menu.numberOfItems > count { menu.insertItem(.separator(), at: count) }
        }

        func position() {
            guard editing.selectedEntity != nil || editing.selectedGroup != nil || session.scenePlayer.selected != nil else { return }
            let group = editing.selectedGroup != nil
            add(
                "position", group ? "Group position…" : "Position and rotation…",
                hint: group
                    ? "Group position\nMove the selected entities together. Apply accepts the preview as one undoable edit."
                    : "Position and rotation\nEdit the selected object's coordinates and supported angles. Apply accepts the preview as one undoable edit.",
                closes: false
            ) {
                var controls = context
                controls.showsTransform = true
                session.selectionActions = controls
            }
        }
        section {
            add(
                "information", "About this selection…", hint: InspectorPage.info.detail,
                reason: { session.canChangeEditorMode ? nil : "Finish the current operation first" }
            ) {
                session.activateSelectionInformation(SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id))
            }
        }
        if editing.selectedGroup != nil {
            section {
                add(
                    "properties", "Shared entity properties…", hint: WorkspaceCommand.editData.hint,
                    reason: { WorkspaceCommand.editData.disabledReason(in: session) }
                ) {
                    session.openDataEditor(entities: true)
                }
                add(
                    "nbt", "Selected entity NBT…", hint: "Edit the same selected entities in Fields or Raw NBT.",
                    reason: { WorkspaceCommand.editData.disabledReason(in: session) }
                ) {
                    session.openDataEditor(entities: true, tab: .nbt)
                }
            }
            section { position() }
            section {
                add("frame", "Frame entity group", hint: commands.command(.frame).detail) { session.frameSelection() }
                add(
                    "deselect", "Deselect entity group", hint: "Deselect entity group\nClear this group selection without deleting its entities.",
                    reason: { editing.preview == nil ? nil : "Apply or cancel the current preview first" }
                ) { session.clearSelection() }
            }
            section {
                add(
                    "delete", "Delete selected entities", hint: EditorCommand.delete.hint(in: session),
                    reason: { EditorCommand.delete.disabledReason(in: session) }
                ) { EditorCommand.delete.perform(in: session) }
            }
        } else if session.scenePlayer.selected != nil {
            section { position() }
            section {
                add("frame", "Frame player", hint: commands.command(.frame).detail) { session.frameSelection() }
                add(
                    "properties", "Player properties…",
                    hint: "Player properties\nEdit the selected player's saved profile and position. Save player writes the profile."
                ) {
                    session.editSelectedPlayer()
                }
                add(
                    "inventory", "Player inventory…",
                    hint: "Player inventory\nEdit the selected player's saved inventory and equipment. Save player writes the profile."
                ) {
                    session.editSelectedPlayer(tab: .inventory)
                }
            }
        } else {
            section {
                position()
                for action in [SelectionActions.Action.move, .selection, .extrude] where commands.actions.contains(action) { add(action) }
            }
            section {
                for action in [SelectionActions.Action.duplicate, .copy, .copyTrimmed, .sample, .isolate, .fill] where commands.actions.contains(action) {
                    add(action)
                }
                for page in InspectorPage.available(in: session, editing: editing).filter(\.isOperation) {
                    add(
                        "inspector." + page.title, page.title + "…", hint: "Open " + page.title + " for the current selection.",
                        reason: {
                            session.canChangeEditorMode ? nil : "Finish the current operation first"
                        }
                    ) { session.openSelectionInspector(page) }
                }
            }
            section {
                for action in [SelectionActions.Action.frame, .inventory] where commands.actions.contains(action) { add(action) }
                let region = editing.selectedEntity == nil && (editing.selection?.volume ?? 0) > 1
                add(
                    "properties", region ? "Entity properties in selection…" : "Properties and data…", hint: WorkspaceCommand.editData.hint,
                    reason: {
                        WorkspaceCommand.editData.disabledReason(in: session)
                    }
                ) { WorkspaceCommand.editData.perform(in: session) }
                if let entity = editing.selectedEntity, EntityEquipmentEditing.supports(entity.data) {
                    add(
                        "equipment", "Equipment…", hint: "Equipment\nEdit the selected creature's armor and held items.",
                        reason: { WorkspaceCommand.editEntities.disabledReason(in: session) }
                    ) {
                        session.openDataEditor(entities: true, tab: .inventory)
                    }
                }
                add(.nbt)
            }
            section {
                for action in [SelectionActions.Action.exportStructure, .exportModel] { add(action) }
            }
            section { add(.delete) }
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
