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
    private var finishing: Task<Void,Never>?
    var hasPlayerPreview: Bool { player != nil && candidate != original }

    func activate(_ mode: EntityTransformMode,in session: EditorSession,entity: WorldEntity? = nil) {
        guard finishing == nil,let editing = session.editing,!editing.busy else { return }
        if enabled,pose(in: session) != nil,(player != nil || editing.selectedEntity == original) { self.mode = mode; return }
        guard editing.preview == nil else { return }
        let source = entity ?? session.scenePlayer.entity.flatMap { session.scenePlayer.selected == nil ? nil : $0 } ?? editing.selectedEntity
        guard let source else { return }
        updates.cancel()
        self.mode = mode; enabled = true
        original = source; candidate = source
        player = source == session.scenePlayer.entity ? session.scenePlayer.displayed : nil
        editing.placement.freezePlacement()
        if player != nil { session.scenePlayer.selectDisplayed(editing: editing) }
        else { session.scenePlayer.clear(); editing.select(source) }
        editing.statusModel.message = "Drag the object, an axis or a rotation ring"
    }

    func pose(in session: EditorSession) -> EntityPose? {
        guard let original,enabled else {
            guard let editing = session.editing,!editing.busy,editing.preview == nil else { return nil }
            return (session.scenePlayer.selected == nil ? editing.selectedEntity : session.scenePlayer.entity).map(EntityPose.init)
        }
        if player != nil {
            guard session.scenePlayer.selected?.id == player?.id else { return nil }
        } else {
            guard session.editing?.selectedEntity == original else { return session.editing?.selectedEntity.map(EntityPose.init) }
            if candidate != original,session.editing?.preview == nil { return session.editing?.selectedEntity.map(EntityPose.init) }
        }
        return candidate.map(EntityPose.init)
    }

    func update(_ pose: EntityPose,in session: EditorSession) {
        if !enabled || self.pose(in: session) == nil || (player == nil && session.editing?.selectedEntity != original) { activate(.move,in: session) }
        guard finishing == nil,enabled,let original,let editing = session.editing,!editing.busy else { return }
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
                if changed == original { editing.preview = nil; return }
                let plan = EntityTransformPlan(before: original,after: changed,label: "Transform entity")
                _ = try plan.edits()
                editing.preview = .entity(plan)
                editing.statusModel.message = "\(plan.label) preview · Apply or Cancel"
            }
        } catch { editing.statusModel.message = error.localizedDescription }
    }

    func finishGesture(in session: EditorSession) {
        guard finishing == nil,candidate != original,let editing = session.editing,editing.brushModel.applyImmediately else { return }
        if hasPlayerPreview {
            finishing = Task { [weak self,weak session] in
                guard let self,let session else { return }
                await applyPlayer(in: session)
                finishing = nil
            }
        }
        else { editing.apply() }
    }

    func supportsPitch(in session: EditorSession) -> Bool {
        let selected = session.scenePlayer.entity.flatMap { session.scenePlayer.selected == nil ? nil : $0 } ?? session.editing?.selectedEntity
        guard let entity = enabled && selected == original ? candidate ?? selected : selected,
              let objects = session.editing?.exportMaterials?.objects,let appearance = EntityAppearance(entity,models: objects),let root = objects.parts[appearance.layer+(appearance.exactBaby ? "_BABY" : "")] else { return false }
        return ArticulatedModel.anchor(root,name: EntityModelParts.isHorse(entity.data) ? "head_parts" : "head",data: entity.data) != nil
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
        finishing?.cancel(); finishing = nil
        updates.cancel()
        player = nil; original = nil; candidate = nil; enabled = false
    }

    func waitUntilIdle() async { await updates.waitUntilIdle(); await finishing?.value }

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
