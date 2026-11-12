import Analysis
import AppKit
import Combine
import DataEditing
import DataUI
import Document
import Editing
import Foundation
import Maps
import Observation
import Rendering
import SwiftUI
import Voxel
import WorldModel

@MainActor final class EditorInteractionHistory: EditorHistoryRecording {
    private struct Field {
        let recordsDuringOperation: Bool
        let observe: () -> Void
        let capture: () -> EditorHistoryChange?
        let rebase: () -> Void
        let rebasePlayers: () -> Void
    }
    private weak var session: DocumentSession?
    private weak var editing: EditingSession?
    private var fields: [Field] = []
    private var subscriptions = Set<AnyCancellable>()
    private var scheduled = false
    private var observing = false
    private var epoch: UInt64 = 0
    private var worldCursor = 0
    private var contentCommand: UUID?
    private var gestures = 0
    private var typing = false
    private var historyVisible = false
    private var sourceReads = 0
    private var initializing = false
    var isPending: Bool {
        sourceReads > 0 || session?.dataWork.accepting == true || session?.entityTransform.running == true || session?.players.busy == true
            || session?.players.inputBusy == true || editing?.objectModel.drafts.inputBusy == true
    }

    init(session: DocumentSession, editing: EditingSession) {
        self.session = session
        self.editing = editing
        initializing = session.workshop.preparingEditor
        register(session: session, editing: editing)
        editing.search.objectWillChange.sink { [weak self] _ in self?.changed() }.store(in: &subscriptions)
        session.players.objectWillChange.sink { [weak self] _ in self?.changed() }.store(in: &subscriptions)
        rebase()
        editing.interactionHistory = self
        observe()
    }

    private func watch<Value: Equatable>(
        _ key: String, _ label: String, read: @escaping @MainActor () -> Value?, write: @escaping @MainActor (Value) -> Void,
        recordsDuringOperation: Bool = false,
        cost: @escaping @MainActor (Value) -> Int = { ($0 as? String).map { 512 + $0.utf8.count * 2 } ?? 512 },
        playerTexts: @escaping @MainActor (Value) -> [String: String] = { _ in [:] },
        affectsPlayers: @escaping @MainActor (Value) -> Bool = { _ in false }
    ) {
        let currentValue: @MainActor () -> Value? = { [weak session = self.session, weak editing = self.editing] in
            guard let session, let editing, session.editing === editing, !editing.retired else { return nil }
            return read()
        }
        let updateValue: @MainActor (Value) -> Void = { [weak session = self.session, weak editing = self.editing] value in
            guard let session, let editing, session.editing === editing, !editing.retired else { return }
            write(value)
        }
        var previous = currentValue()
        fields.append(
            Field(
                recordsDuringOperation: recordsDuringOperation,
                observe: { _ = currentValue() },
                capture: {
                    let current = currentValue()
                    defer { previous = current }
                    guard let before = previous, let after = current, before != after else { return nil }
                    return EditorHistoryChange(
                        key: key, label: label, before: before, after: after,
                        estimatedBytes: cost(before) + cost(after), read: currentValue, write: updateValue, playerTexts: playerTexts,
                        affectsPlayers: affectsPlayers(before) || affectsPlayers(after))
                }, rebase: { previous = currentValue() },
                rebasePlayers: {
                    let current = currentValue()
                    let values = [previous, current].compactMap { $0 }
                    if values.contains(where: { affectsPlayers($0) || !playerTexts($0).isEmpty }) { previous = current }
                }))
    }

    private func watch<Owner: AnyObject, Value: Equatable>(
        _ owner: Owner, _ path: ReferenceWritableKeyPath<Owner, Value>, _ key: String, _ label: String, recordsDuringOperation: Bool = false
    ) {
        watch(
            key, label, read: { [weak owner] in owner.map { $0[keyPath: path] } }, write: { [weak owner] in owner?[keyPath: path] = $0 },
            recordsDuringOperation: recordsDuringOperation)
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        withObservationTracking {
            guard let session, let editing else { return }
            _ = session.openingStage
            _ = session.closing
            _ = session.workshop.documentForPresentation
            _ = session.workshop.preparingEditor
            _ = session.dataWork.accepting
            _ = session.entityTransform.running
            _ = session.players.inputBusy
            _ = editing.objectModel.drafts.inputBusy
            _ = editing.busy
            _ = editing.retired
            _ = editing.blockTransform.isRunning
            _ = editing.placement.reading
            _ = editing.placement.drawingStructureStroke
            _ = editing.brushModel.strokeActive
            _ = editing.editHistory.recordingEpoch
            _ = editing.editHistory.currentWorldCursor
            for field in fields { field.observe() }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observing = false
                self?.changed()
            }
        }
    }

    private func changed() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.scheduled = false
            if self.gestures == 0, !self.typing { self.flush() }
            self.observe()
        }
    }

    func flush() {
        guard gestures == 0, let session, let editing, !editing.retired else { return }
        if session.workshop.preparingEditor {
            initializing = true
            rebase()
            return
        }
        if initializing {
            initializing = false
            rebase()
            return
        }
        guard session.editing === editing, !session.closing, session.openingStage == nil,
            session.workshop.documentForPresentation === session,
            epoch == editing.editHistory.recordingEpoch
        else {
            rebase()
            return
        }
        guard !editing.editHistory.running, !editing.navigatingHistory else { return }
        guard !editing.busy, !isPending,
            !session.players.inputBusy, !editing.objectModel.drafts.inputBusy, !editing.blockTransform.isRunning,
            !editing.placement.reading,
            !editing.brushModel.strokeActive, !editing.placement.drawingStructureStroke
        else {
            record(fields.filter(\.recordsDuringOperation).compactMap { $0.capture() }, in: editing)
            return
        }
        let changes = fields.compactMap { $0.capture() }
        if let command = editing.editHistory.currentContentCommand,
            editing.editHistory.currentWorldCursor != worldCursor || command != contentCommand
        {
            if !editing.editHistory.recordEditorState(changes, for: command) {
                editing.statusModel.showActionError("The content change is in history. Its editor preview exceeded the history memory limit and was released.")
            }
        } else {
            record(changes, in: editing)
        }
        worldCursor = editing.editHistory.currentWorldCursor
        contentCommand = editing.editHistory.currentContentCommand
        historyVisible = session.toolWorkspace == .history
        editing.updateHistoryStatus()
    }

    private func record(_ changes: [EditorHistoryChange], in editing: EditingSession) {
        guard !changes.isEmpty else { return }
        if !editing.editHistory.recordEditor(changes, label: label(for: changes), preservingRedo: preservesRedo(changes)) {
            for change in changes { change.apply(forward: false) }
            editing.statusModel.showActionError("This action exceeds the editor history memory limit. The previous editor state was kept.")
            rebase()
        }
        editing.updateHistoryStatus()
    }

    func rebase() {
        for field in fields { field.rebase() }
        worldCursor = editing?.editHistory.currentWorldCursor ?? 0
        contentCommand = editing?.editHistory.currentContentCommand
        epoch = editing?.editHistory.recordingEpoch ?? 0
        historyVisible = session?.toolWorkspace == .history
    }

    func beginGesture() {
        typing = false
        flush()
        gestures += 1
    }
    func endGesture() {
        gestures = max(0, gestures - 1)
        changed()
    }
    func beginText() { typing = true }
    func endText() {
        typing = false
        changed()
    }
    func finishInput() {
        gestures = 0
        typing = false
        changed()
    }
    func beginSourceRead() {
        flush()
        sourceReads += 1
    }
    func endSourceRead() {
        sourceReads = max(0, sourceReads - 1)
        if sourceReads == 0 {
            for field in fields { field.rebasePlayers() }
            epoch = editing?.editHistory.recordingEpoch ?? 0
            if worldCursor == editing?.editHistory.currentWorldCursor { contentCommand = editing?.editHistory.currentContentCommand }
            flush()
        }
        changed()
    }

    private func preservesRedo(_ changes: [EditorHistoryChange]) -> Bool {
        guard historyVisible || session?.toolWorkspace == .history else { return false }
        let navigation = Set([
            "workspace", "session.toolControlsShown", "session.toolControlsContext", "session.lightingShown", "placement", "session.maps.slice",
        ])
        return changes.allSatisfy { navigation.contains($0.key) }
    }

    private func label(for changes: [EditorHistoryChange]) -> String? {
        guard let first = changes.first, let session, let editing else { return nil }
        switch first.key {
        case "workspace":
            switch session.destination {
            case .scene: return "Choose " + (editing.usesTerrainBrush ? "Terrain" : editing.brushModel.pointerTool.rawValue)
            case .map: return "Open map"
            case .atlas: return "Open World atlas"
            case .tools(let section): return "Open " + section.rawValue
            case .data(let context): return "Open " + context.tab.rawValue
            }
        case "selection": return editing.cornerA == nil ? "Clear selection" : "Select " + editing.selectionName
        case "preview":
            return editing.preview == nil && !editing.blockTransform.active
                ? "Cancel preview" : editing.previewHistoryLabel.map { $0 + " preview" } ?? "Change preview"
        default: return first.label
        }
    }

    private func register(session: DocumentSession, editing: EditingSession) {
        watch(
            "workspace", "Change workspace", read: { [weak session] in session?.historyWorkspace },
            write: { [weak session] in session?.restoreHistoryWorkspace($0) })
        watch(
            "selection", "Select", read: { [weak editing] in editing?.selectionModel.snapshot },
            write: { [weak editing] in editing?.selectionModel.restore($0) },
            cost: editorHistorySelectionBytes)
        watch(
            "selection.region", "Change selection region", read: { [weak editing] in editing.map { $0.selectionModel.region } },
            write: { [weak editing] in editing?.selectionModel.region = $0 }, cost: { $0.map(editorHistorySelectionBytes) ?? 0 })
        watch(editing.selectionModel, \.pickingCorner, "selection.picking", "Choose selection corner")
        watch(
            "editing.brushModel.pointerTool", "Choose tool", read: { [weak editing] in editing?.brushModel.pointerTool },
            write: { [weak editing] in editing?.restorePointerTool($0) })
        watch(editing.brushModel, \.brushRadius, "editing.brushModel.brushRadius", "Brush size")
        watch(editing.brushModel, \.brushShape, "editing.brushModel.brushShape", "Brush shape")
        watch(editing.brushModel, \.brushAxis, "editing.brushModel.brushAxis", "Brush axis")
        watch(editing.brushModel, \.brushHeight, "editing.brushModel.brushHeight", "Brush height")
        watch(editing.brushModel, \.planeY, "editing.brushModel.planeY", "Build plane")
        watch(editing.brushModel, \.placeBlocks, "editing.brushModel.placeBlocks", "Paint placement mode")
        watch(editing.brushModel, \.brushOperation, "editing.brushModel.brushOperation", "Terrain operation")
        watch(editing.brushModel, \.lastTerrainOperation, "editing.brushModel.lastTerrainOperation", "Terrain mode")
        watch(editing.brushModel, \.terrainShape, "editing.brushModel.terrainShape", "Terrain brush shape")
        watch(editing.brushModel, \.terrainAmount, "editing.brushModel.terrainAmount", "Terrain amount")
        watch(editing.brushModel, \.terrainTargetY, "editing.brushModel.terrainTargetY", "Terrain target height")
        watch(editing.brushModel, \.terrainLevelMode, "editing.brushModel.terrainLevelMode", "Terrain level mode")
        watch(editing.brushModel, \.terrainFill, "editing.brushModel.terrainFill", "Terrain fill")
        watch(editing.brushModel, \.moveWithTerrain, "editing.brushModel.moveWithTerrain", "Move objects with terrain")
        watch(editing.brushModel, \.applyImmediately, "editing.brushModel.applyImmediately", "Apply mode")
        watch(editing.brushModel, \.eraseBlocks, "editing.brushModel.eraseBlocks", "Erase blocks")
        watch(editing.brushModel, \.eraseCreatures, "editing.brushModel.eraseCreatures", "Erase entities")
        watch(editing.brushModel, \.eraseItems, "editing.brushModel.eraseItems", "Erase items")
        watch(editing.brushModel, \.extrudeDistance, "editing.brushModel.extrudeDistance", "Extrude distance")
        watch(editing.materialModel, \.blockIdentifier, "editing.materialModel.blockIdentifier", "Choose material")
        watch(editing.materialModel, \.replaceIdentifier, "editing.materialModel.replaceIdentifier", "Replacement material")
        watch(editing.materialModel, \.replaceAll, "editing.materialModel.replaceAll", "Replace all states")
        watch(editing.materialModel, \.replaceMatch, "editing.materialModel.replaceMatch", "Replacement match")
        watch(editing.materialModel, \.filterExpression, "editing.materialModel.filterExpression", "Material filter")
        watch(editing.materialModel, \.mixture, "editing.materialModel.mixture", "Material mixture")
        watch(editing.materialModel, \.mixtureSeed, "editing.materialModel.mixtureSeed", "Mixture seed")
        watch(editing.materialModel, \.gradient, "editing.materialModel.gradient", "Material gradient")
        watch(editing.materialModel.replacement, \.blockIdentifier, "replacement.material", "Replacement destination")
        watch(editing.materialModel.replacement, \.filterExpression, "replacement.filter", "Replacement condition")
        watch(editing.materialModel.replacement, \.mixture, "replacement.mixture", "Replacement mixture")
        watch(editing.materialModel.replacement, \.mixtureSeed, "replacement.seed", "Replacement mixture seed")
        watch(editing.materialModel.replacement, \.gradient, "replacement.gradient", "Replacement distribution")
        watch(editing.groundModel, \.cleanupOperation, "editing.groundModel.operation", "Cleanup operation")
        watch(editing.groundModel, \.protectedSpace, "editing.groundModel.protectedSpace", "Protected space copy")
        watch(editing.groundModel, \.morphologyRadius, "editing.groundModel.morphologyRadius", "Morphology radius")
        watch(editing.groundModel, \.shapeMaterial, "editing.groundModel.shapeMaterial", "Shape fill material")
        watch(editing.groundModel, \.groundWallThickness, "editing.groundModel.groundWallThickness", "Ground wall thickness")
        watch(editing.groundModel, \.groundKeep, "editing.groundModel.groundKeep", "Ground keep filter")
        watch(editing.groundModel, \.groundRemove, "editing.groundModel.groundRemove", "Ground remove filter")
        watch(editing.groundModel, \.layerMinimum, "editing.groundModel.layerMinimum", "Layer minimum")
        watch(editing.groundModel, \.layerMaximum, "editing.groundModel.layerMaximum", "Layer maximum")
        watch(editing.groundModel, \.layerFilter, "editing.groundModel.layerFilter", "Layer filter")
        watch(editing.groundModel, \.layerReplacement, "editing.groundModel.layerReplacement", "Layer replacement")
        watch(editing.groundModel, \.keepCrops, "editing.groundModel.keepCrops", "Keep crops")
        watch(editing.generationModel, \.selectedGenerator, "editing.generation.generator", "Structure generator")
        watch(editing.generationModel, \.profile, "editing.generation.profile", "Ground and dome profile")
        watch(editing.generationModel, \.seed, "editing.generation.seed", "Generation seed")
        watch(
            "editing.pasteOptions", "Paste options", read: { [weak editing] in editing?.pasteOptions },
            write: { [weak editing] in editing?.pasteOptions = $0 }, cost: { 512 + $0.filter.utf8.count * 2 })
        watch(editing, \.transformAxis, "editing.transformAxis", "Rotation axis")
        watch(editing, \.mirrorAxis, "editing.mirrorAxis", "Mirror axis")
        watch(editing, \.clipboardAnchor, "editing.clipboardAnchor", "Clipboard anchor")
        watch(editing, \.fragmentName, "editing.fragmentName", "Structure name")
        watch(editing, \.fragmentTags, "editing.fragmentTags", "Structure tags")
        watch(editing.placement, \.spacing, "editing.placement.spacing", "Stamp spacing")
        watch(editing.objectModel, \.nbtPath, "editing.objectModel.nbtPath", "NBT path")
        watch(editing.objectModel, \.nbtValue, "editing.objectModel.nbtValue", "NBT value")
        watch(
            "object.input", "Edit object input", read: { [weak editing] in editing?.objectModel.drafts.historyState },
            write: { [weak editing] value in
                guard let editing else { return }
                editing.objectModel.drafts.restoreHistory(value, revision: editing.documentRevision)
            }, cost: { $0.estimatedBytes })
        watch(
            "player.input", "Edit player input", read: { [weak session] in session?.players.historyState },
            write: { [weak session] in session?.players.restoreHistory($0) }, cost: { $0.estimatedBytes }, playerTexts: { $0.texts },
            affectsPlayers: { _ in true })
        watch(editing.projections, \.shown, "editing.projections.shown", "Selection preview")
        watch(editing.projections, \.mode, "editing.projections.mode", "Selection preview mode")
        watch(editing.projections, \.layers, "editing.projections.layers", "Selection preview layers")
        watch(editing.projections, \.coloring, "editing.projections.coloring", "Selection preview coloring")
        watch(session, \.viewOptions, "session.viewOptions", "View settings", recordsDuringOperation: true)
        watch(session, \.clipMode, "session.clipMode", "Clipping mode")
        watch(session, \.paletteTab, "session.paletteTab", "Palette tab")
        watch(session, \.replacementShown, "session.replacementShown", "Replacement settings")
        watch(session, \.copyOptionsShown, "session.copyOptionsShown", "Copy placement settings")
        watch(session, \.fileFragmentsShown, "session.fileFragmentsShown", "Files content")
        watch(session, \.lightingShown, "session.lightingShown", "Lighting controls")
        watch(session, \.toolControlsShown, "session.toolControlsShown", "Tool controls")
        watch(session, \.toolControlsContext, "session.toolControlsContext", "Tool context")
        watch(session, \.inspectorPage, "inspector.page", "Inspector tab")
        watch(session, \.inspectorBrushSettingsShown, "inspector.brush", "Brush settings")
        watch(
            "search", "Search settings", read: { [weak editing] in editing?.search.settings },
            write: { [weak editing] in editing?.search.restoreSettings($0) }, cost: { $0.estimatedBytes })
        watch(session, \.input.prefersLook, "input.mode", "Fly mode")
        watch(
            "wiki", "Browse Wiki", read: { [weak session] in session?.wiki.navigation },
            write: { [weak session] in session?.wiki.restoreNavigation($0) })
        watch(
            "wiki.catalog", "Search Wiki", read: { [weak session] in session?.wiki.index?.navigation },
            write: { [weak session] in session?.wiki.index?.restoreNavigation($0) }, cost: { $0.estimatedBytes })
        watch(
            "model.playback", "Model playback", read: { [weak session] in session?.modelPlayback.historyState },
            write: { [weak session] in session?.modelPlayback.restoreHistory($0) }, cost: { 512 + ($0.target?.key.count ?? 0) })
        watch(
            "effect.playback", "Effect playback", read: { [weak session] in session?.effectPlayback.historyState },
            write: { [weak session] in session?.effectPlayback.restoreHistory($0) })
        watch(session.maps, \.projection, "session.maps.projection", "Map projection")
        watch(session.maps, \.mode, "session.maps.mode", "Map mode")
        watch(session.maps, \.slice, "session.maps.slice", "Map slice")
        watch(session.maps, \.entityFilter, "session.maps.entityFilter", "Map entity filter")
        watch(session.maps, \.colorStyle, "session.maps.colorStyle", "Map colors")
        watch(session.maps, \.chunkGrid, "session.maps.chunkGrid", "Map chunk grid")
        watch(session.maps, \.creatures, "session.maps.creatures", "Map entity markers")
        watch(session.maps, \.names, "session.maps.names", "Map entity names")
        watch(
            "clipboard", "Copy", read: { [weak editing] in editing?.clipboardHistoryState },
            write: { [weak editing] in editing?.restoreClipboardHistory($0) }, cost: { $0.estimatedBytes })
        watch(
            "preview", "Change preview", read: { [weak editing] in editing?.previewHistoryState },
            write: { [weak editing] in editing?.restorePreviewHistory($0) }, cost: { $0.estimatedBytes })
        watch(
            "placement", "Placement mode", read: { [weak editing] in editing?.placement.historyState },
            write: { [weak editing] in editing?.placement.restoreHistory($0) }, cost: { $0.estimatedBytes })
        watch(
            "scene.player", "Select player", read: { [weak session] in session?.scenePlayer.historyState },
            write: { [weak session] in session?.scenePlayer.restoreHistory($0) },
            cost: { ($0.entity.map { editorHistoryNBTBytes($0.data) } ?? 0) * 4 + 4096 }, affectsPlayers: { _ in true })
        watch(
            "entity.transform", "Transform object preview", read: { [weak session] in session.map { $0.entityTransform.historyState(in: $0) } },
            write: { $0.restore() },
            cost: { ($0.original.map { editorHistoryNBTBytes($0.data) } ?? 0) + ($0.candidate.map { editorHistoryNBTBytes($0.data) } ?? 0) + 4096 },
            affectsPlayers: { $0.player != nil })
        watch(session.entityTransform, \.snap, "entity.snap", "Snap object")
        watch(
            "selection.inspector", "Selection inspector tab", read: { [weak session] in session?.selectionInspectorPage },
            write: { [weak session, weak editing] page in
                guard let session, let editing else { return }
                session.selectionInspector = (SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id), page)
            })
        for tab in ScenePaletteTab.allCases {
            guard let browser = session.paletteBrowsers[tab] else { continue }
            watch(
                "catalog.\(tab.rawValue)", "Browse \(tab.rawValue.lowercased())", read: { [weak browser] in browser?.navigation },
                write: { [weak browser] in browser?.restoreNavigation($0) }, cost: { $0.estimatedBytes })
        }
    }
}

struct EditorHistoryInput: NSViewRepresentable {
    let session: DocumentSession
    final class InputView: NSView {
        weak var session: DocumentSession?
        var history: EditorInteractionHistory? { session?.interactionHistory }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    @MainActor final class Coordinator {
        var monitor: Any?
        var inputObservers: [NSObjectProtocol] = []
        private weak var history: EditorInteractionHistory?
        private var mouseGesture: UUID?
        private var pressedKeys = Set<UInt16>()

        func bind(_ next: EditorInteractionHistory?) {
            guard history !== next else { return }
            finish()
            history = next
        }

        func finish() {
            mouseGesture = nil
            pressedKeys.removeAll()
            history?.finishInput()
        }

        @discardableResult func receive(_ event: NSEvent, in view: InputView) -> Bool {
            guard let window = view.window, event.window === window else { return false }
            bind(view.history)
            guard let history else { return false }
            switch event.type {
            case .leftMouseDown:
                endMouse()
                let gesture = UUID()
                mouseGesture = gesture
                history.beginGesture()
                if tracksMouse(in: window, at: event.locationInWindow) {
                    RunLoop.main.perform(inModes: [.default]) { [weak self] in
                        MainActor.assumeIsolated {
                            guard self?.mouseGesture == gesture else { return }
                            self?.endMouse()
                        }
                    }
                }
            case .leftMouseUp:
                endMouse()
            case .keyDown:
                let nativeUndo =
                    event.modifierFlags.intersection([.command, .control, .option]) == .command
                    && (event.keyCode == ViewportKey.z || event.charactersIgnoringModifiers?.lowercased() == "z")
                if nativeUndo, let text = window.firstResponder as? NSTextView {
                    history.beginText()
                    (event.modifierFlags.contains(.shift) ? NativeTextUndo.redo : .undo).perform(in: text)
                    return true
                } else if event.modifierFlags.contains(.command) {
                    finish()
                    history.flush()
                } else if let text = window.firstResponder as? NSTextView {
                    if text.isFieldEditor && (event.keyCode == 36 || event.keyCode == 48) { history.endText() } else { history.beginText() }
                } else if !event.isARepeat, pressedKeys.insert(event.keyCode).inserted {
                    history.beginGesture()
                }
            case .keyUp:
                if pressedKeys.remove(event.keyCode) != nil { history.endGesture() }
            default: break
            }
            return false
        }

        private func endMouse() {
            guard mouseGesture != nil else { return }
            mouseGesture = nil
            history?.endGesture()
        }

        private func tracksMouse(in window: NSWindow, at point: CGPoint) -> Bool {
            guard let content = window.contentView else { return false }
            var target = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
            while let view = target {
                if view is NSControl { return true }
                target = view.superview
            }
            return false
        }

        func receive(_ name: Notification.Name, sourceView: NSView?, sourceWindow: NSWindow?, in view: InputView) {
            guard let window = view.window else { return }
            switch name {
            case NSText.didEndEditingNotification:
                guard sourceView?.window === window else { return }
                bind(view.history)
                history?.endText()
                return
            case NSWindow.didResignKeyNotification:
                guard sourceWindow === window else { return }
            case NSMenu.didEndTrackingNotification:
                guard window.isKeyWindow || window.isMainWindow else { return }
            default: break
            }
            bind(view.history)
            finish()
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.session = session
        let coordinator = context.coordinator
        coordinator.bind(view.history)
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp]) {
            [weak view, weak coordinator] event in
            let consumed = MainActor.assumeIsolated {
                guard let view else { return false }
                return coordinator?.receive(event, in: view) == true
            }
            return consumed ? nil : event
        }
        for name in [
            NSText.didEndEditingNotification, NSMenu.didEndTrackingNotification, NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification,
        ] {
            coordinator.inputObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak view, weak coordinator] notification in
                    let name = notification.name
                    let sourceView = notification.object as? NSView
                    let sourceWindow = notification.object as? NSWindow
                    MainActor.assumeIsolated {
                        if let view { coordinator?.receive(name, sourceView: sourceView, sourceWindow: sourceWindow, in: view) }
                    }
                })
        }
        return view
    }
    func updateNSView(_ view: InputView, context: Context) {
        view.session = session
        context.coordinator.bind(view.history)
    }
    static func dismantleNSView(_ view: InputView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        for observer in coordinator.inputObservers { NotificationCenter.default.removeObserver(observer) }
        coordinator.finish()
        view.session = nil
    }
}
