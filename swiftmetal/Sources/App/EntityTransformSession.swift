import Foundation
import Observation

enum EntityTransformMode: String, CaseIterable { case move = "Move",rotate = "Rotate" }

@Observable @MainActor final class EntityTransformSession {
    var mode: EntityTransformMode = .move
    var enabled = false
    var snap = false
    private(set) var original: WorldEntity?
    private(set) var candidate: WorldEntity?
    private var player: PlayerData?
    private let updates = InputQueue<EntityPose>()
    var hasPlayerPreview: Bool { player != nil && candidate != original }

    func activate(_ mode: EntityTransformMode,in session: EditorSession,entity: WorldEntity? = nil) {
        guard let editing = session.editing,!editing.busy else { return }
        if pose(in: session) != nil { self.mode = mode; return }
        guard editing.preview == nil else { return }
        let source = entity ?? session.scenePlayer.entity.flatMap { session.scenePlayer.selected == nil ? nil : $0 } ?? editing.selectedEntity
        guard let source else { return }
        updates.cancel()
        self.mode = mode; enabled = true
        original = source; candidate = source
        player = source == session.scenePlayer.entity ? session.scenePlayer.displayed : nil
        editing.placement.freezePlacement()
        if player != nil { session.scenePlayer.selectDisplayed(editing: editing) }
        else { editing.select(source) }
        editing.statusModel.message = mode == .move ? "Drag an axis · Snap is optional" : "Drag Yaw or Pitch · Apply or Cancel"
    }

    func pose(in session: EditorSession) -> EntityPose? {
        guard enabled,let original else { return nil }
        if player != nil {
            guard session.scenePlayer.selected?.id == player?.id else { return nil }
        } else {
            guard session.editing?.selectedEntity == original else { return nil }
            if candidate != original,session.editing?.preview == nil { return nil }
        }
        return candidate.map(EntityPose.init)
    }

    func update(_ pose: EntityPose,in session: EditorSession) {
        guard enabled,let original,let editing = session.editing,!editing.busy else { return }
        do {
            let changed = try EntityTransform.applying(pose,to: original)
            candidate = changed
            if let player {
                updates.send(pose) { [weak self,weak session] pose,_,ticket in
                    guard let self,let session,updates.accepts(ticket),session.scenePlayer.selected?.id == player.id else { return }
                    let entity = try? EntityTransform.applying(pose,to: original)
                    guard let entity,case .compound(var fields) = player.player else { return }
                    fields["Pos"] = entity.data["Pos"]; fields["Rotation"] = entity.data["Rotation"]
                    session.showPlayer(player.replacing(.compound(fields)))
                    await session.waitForPlayerGeometry()
                }
            } else {
                let plan = EntityTransformPlan(before: original,after: changed,label: mode == .rotate ? "Rotate entity" : "Move entity")
                _ = try plan.edits()
                editing.preview = .entity(plan)
                editing.statusModel.message = "\(plan.label) preview · Apply or Cancel"
            }
        } catch { editing.statusModel.message = error.localizedDescription }
    }

    func applyPlayer(in session: EditorSession) async {
        await updates.waitUntilIdle()
        guard let player,let candidate,let editing = session.editing,session.scenePlayer.selected?.id == player.id else { return }
        if !session.players.players.contains(where: { $0.id == player.id }) { await session.players.reload() }
        guard session.players.world == player.world,!session.closing else { return }
        if session.players.chosen != player.id { session.players.choose(player.id) }
        do {
            guard case .compound(var fields) = try SNBT.decode(session.players.text) else { throw WorldError.invalid("Invalid player data") }
            fields["Pos"] = candidate.data["Pos"]; fields["Rotation"] = candidate.data["Rotation"]
            session.players.text = try SNBT.encode(.compound(fields))
            session.showPlayer(player.replacing(.compound(fields)))
            await session.waitForPlayerGeometry()
            self.player = nil; enabled = false; original = nil; self.candidate = nil
            editing.statusModel.message = "Player position updated · Save player writes the profile"
        } catch { editing.statusModel.message = error.localizedDescription }
    }

    func cancel(in session: EditorSession) {
        let restored = player
        reset()
        if let restored { session.showPlayer(restored) }
    }

    func reset() {
        updates.cancel()
        player = nil; original = nil; candidate = nil; enabled = false
    }

    func waitUntilIdle() async { await updates.waitUntilIdle() }

    func savePlayer(in session: EditorSession) async {
        if hasPlayerPreview { await applyPlayer(in: session) }
        guard let selected = session.scenePlayer.selected else { return }
        if !session.players.players.contains(where: { $0.id == selected.id }) { await session.players.reload() }
        guard session.scenePlayer.selected?.id == selected.id,session.players.world == selected.world,!session.closing else { return }
        if session.players.chosen != selected.id { session.players.choose(selected.id) }
        if await session.players.save(),let saved = session.players.selected { session.showPlayer(saved) }
        session.editing?.statusModel.message = session.players.status
    }
}
