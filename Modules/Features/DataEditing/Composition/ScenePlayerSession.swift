import Editing
import Meshing
import MapsCore
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor final class ScenePlayerSession {
    private(set) var selected: PlayerData?
    private(set) var selectedShape: EntityShape?
    private(set) var displayed: PlayerData?
    private(set) var entity: WorldEntity?
    private(set) var revision: UInt64 = 0
    private let picking = LatestTask()
    var selectedEntity: WorldEntity? { selected == nil ? nil : entity }

    func show(_ player: PlayerData,entity: WorldEntity,shape: EntityShape? = nil) {
        revision &+= 1
        displayed = player; self.entity = entity
        if selected != nil { selected = player; selectedShape = shape }
    }

    func pick(_ ray: BlockRay,editing: EditingSession,extending: Bool) {
        picking.start { [weak self] ticket in
            guard let self else { return }
            let target = try? await ray.target { try await editing.document.column($0) }
            let shape: EntityShape?
            if case .entity(let found) = target { shape = try? await ray.entityShape?(found) }
            else { shape = nil }
            guard picking.accepts(ticket),editing.brushModel.pointerTool == .select,editing.preview == nil,!editing.brushModel.strokeActive else { return }
            if case .entity(let found) = target,found == entity,let displayed {
                editing.clear()
                selected = displayed
                selectedShape = shape
                editing.projections.showEntity(found)
            } else {
                selected = nil
                selectedShape = nil
                switch target {
                case .entity(let entity): editing.select(entity)
                case .block(let hit): editing.choose(hit.position,extending: extending)
                case nil: break
                }
            }
        }
    }

    func selectDisplayed(editing: EditingSession) {
        guard let displayed,let entity else { return }
        editing.clear(); selected = displayed
        editing.projections.showEntity(entity)
    }

    func cancelPicking() { picking.cancel() }
    func clear() { cancelPicking(); selected = nil; selectedShape = nil }
    func reset() { clear(); displayed = nil; entity = nil; revision &+= 1 }
    func waitUntilIdle() async { await picking.wait() }
}
