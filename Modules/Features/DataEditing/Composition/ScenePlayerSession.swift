import Assets
import Concurrency
import Diagnostics
import Editing
import Foundation
import MapsCore
import Meshing
import Observation
import Rendering
import Streaming
import WorldModel

@Observable @MainActor final class ScenePlayerSession {
    private(set) var selected: PlayerData?
    private(set) var selectedShape: EntityShape?
    private(set) var displayed: PlayerData?
    private(set) var entity: WorldEntity?
    private(set) var revision: UInt64 = 0
    private let picking = LatestTask()
    private let geometry = LatestTask()
    private let worker = WorkPool(name: "Player models", count: 1)
    var selectedEntity: WorldEntity? { selected == nil ? nil : entity }
    struct HistoryState: Equatable {
        let selected: PlayerData?
        let displayed: PlayerData?
        let entity: WorldEntity?
        let shape: EntityShape?
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.selected?.id == rhs.selected?.id && lhs.displayed?.id == rhs.displayed?.id && lhs.entity == rhs.entity
        }
    }
    var historyState: HistoryState { HistoryState(selected: selected, displayed: displayed, entity: entity, shape: selectedShape) }
    func restoreHistory(_ state: HistoryState) {
        picking.cancel()
        geometry.cancel()
        selected = state.selected
        displayed = state.displayed
        entity = state.entity
        selectedShape = state.shape
        revision &+= 1
    }

    func show(_ player: PlayerData, entity: WorldEntity, shape: EntityShape? = nil) {
        revision &+= 1
        displayed = player
        self.entity = entity
        if selected != nil {
            selected = player
            selectedShape = shape
        }
    }

    static func makeEntity(_ player: PlayerData) -> WorldEntity? {
        guard case .compound(var data) = player.player else { return nil }
        data["id"] = .string("minecraft:player")
        data["CustomName"] = .string(player.name)
        return try? WorldEntity.read(.list(type: 10, [.compound(data)])).first
    }

    func prepare(
        _ player: PlayerData, editing: EditingSession, renderer: MetalRenderer, shapes: EntityShapeCache?, coalescing: Bool = false,
        changed: @escaping @MainActor () -> Void
    ) {
        guard let materials = editing.exportMaterials, let entity = Self.makeEntity(player) else { return }
        let worker = worker
        geometry.start(coalescing: coalescing) { [self] ticket in
            do {
                guard let built = try await worker.run({ try SceneObjects.build([entity], materials: materials) }) else {
                    throw WorldError.invalid("Player model resources are unavailable")
                }
                let shape = try? await shapes?.shape(entity)
                guard geometry.accepts(ticket), !editing.retired else { return }
                try await renderer.setSceneObjects(built)
                guard geometry.accepts(ticket), !editing.retired else { return }
                show(player, entity: entity, shape: shape)
                changed()
                if selected?.id == player.id { editing.projections.showEntity(entity) }
            } catch {
                guard geometry.accepts(ticket), !editing.retired else { return }
                try? await renderer.setSceneObjects(nil)
                guard geometry.accepts(ticket), !editing.retired else { return }
                if selected != nil { editing.projections.update(nil) }
                clearPresentation()
                changed()
                editing.issues?.report("Cannot show \(player.name): \(error.localizedDescription)")
            }
        }
    }

    func hide(renderer: MetalRenderer?) async {
        reset()
        try? await renderer?.setSceneObjects(nil)
    }

    func pick(_ ray: BlockRay, editing: EditingSession, extending: Bool, onSelection: (@MainActor () -> Void)? = nil) {
        guard !editing.playerPreview else { return }
        let selection = editing.selectionModel.targetVersion
        picking.start { [weak self] ticket in
            guard let self else { return }
            do {
                let target = try await ray.target { try await editing.document.column($0) }
                let shape: EntityShape?
                if case .entity(let found) = target { shape = try await ray.entityShape?(found) } else { shape = nil }
                guard picking.accepts(ticket), editing.selectionModel.targetVersion == selection,
                    editing.brushModel.pointerTool == .select, editing.preview == nil, !editing.playerPreview, !editing.brushModel.strokeActive
                else {
                    return
                }
                if case .entity(let found) = target, found == entity, let displayed {
                    editing.clear()
                    selected = displayed
                    selectedShape = shape
                    editing.projections.showEntity(found)
                } else {
                    selected = nil
                    selectedShape = nil
                    switch target {
                    case .entity(let entity):
                        if extending, editing.selectionModel.pickingCorner == nil, editing.selectedGroup != nil || editing.selectedEntity != nil {
                            try await editing.toggleEntitySelection(entity, current: { self.picking.accepts(ticket) })
                        } else {
                            editing.select(entity)
                        }
                    case .block(let hit): editing.choose(hit.position, extending: extending)
                    case nil: return
                    }
                }
                onSelection?()
            } catch is CancellationError {
            } catch {
                guard picking.accepts(ticket), !editing.retired, editing.brushModel.pointerTool == .select, editing.preview == nil,
                    !editing.playerPreview, !editing.brushModel.strokeActive
                else { return }
                editing.fail(error, "Unable to select target")
            }
        }
    }

    func selectDisplayed(editing: EditingSession) {
        guard editing.preview == nil, !editing.playerPreview, let displayed, let entity else { return }
        editing.clear()
        selected = displayed
        editing.projections.showEntity(entity)
    }

    func cancelPicking() { picking.cancel() }
    func cancelPreparation() { geometry.cancel() }
    func clear() {
        cancelPicking()
        selected = nil
        selectedShape = nil
    }
    private func clearPresentation() {
        clear()
        displayed = nil
        entity = nil
        revision &+= 1
    }
    func reset() {
        cancelPreparation()
        clearPresentation()
    }
    func waitForGeometry() async { await geometry.wait() }
    func waitUntilIdle() async { await picking.wait() }
}
