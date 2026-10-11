import Editing
import Document
import Voxel
import Meshing
import MapsCore
import Formats
import Concurrency
import WorldModel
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
    private weak var editing: EditingSession?
    private let updates = InputQueue<EntityPose>()
    private var finishing: Task<Void,Never>?
    private var generation: UInt64 = 0
    var hasPlayerPreview: Bool { player != nil && candidate != original }

    func activate(_ mode: EntityTransformMode,in session: DocumentSession,entity: WorldEntity? = nil) {
        guard finishing == nil,let editing = session.editing,!editing.busy else { return }
        if enabled,pose(in: session) != nil,(player != nil || editing.selectedEntity == original) { self.mode = mode; return }
        guard editing.preview == nil else { return }
        let source = entity ?? session.scenePlayer.entity.flatMap { session.scenePlayer.selected == nil ? nil : $0 } ?? editing.selectedEntity
        guard let source else { return }
        freeze()
        self.mode = mode; enabled = true
        self.editing = editing
        original = source; candidate = source
        player = source == session.scenePlayer.entity ? session.scenePlayer.displayed : nil
        editing.placement.freezePlacement()
        if player != nil { session.scenePlayer.selectDisplayed(editing: editing) }
        else { session.scenePlayer.clear(); editing.select(source) }
        editing.statusModel.message = "Drag the object, an axis or a rotation ring"
    }

    func pose(in session: DocumentSession) -> EntityPose? {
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

    func update(_ pose: EntityPose,in session: DocumentSession) {
        if !enabled || self.pose(in: session) == nil || (player == nil && session.editing?.selectedEntity != original) { activate(.move,in: session) }
        guard finishing == nil,enabled,let original,let editing = session.editing,!editing.busy else { return }
        do {
            let changed = try EntityTransform.applying(pose,to: original)
            candidate = changed
            if let player {
                editing.playerPreview = changed != original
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

    func referencePose(in session: DocumentSession) -> EntityPose? {
        if enabled,let original,
           player != nil && player?.id == session.scenePlayer.selected?.id || player == nil && session.editing?.selectedEntity == original {
            return EntityPose(original)
        }
        return pose(in: session)
    }

    func finishGesture(in session: DocumentSession,immediately: Bool? = nil) {
        guard finishing == nil,candidate != original,let editing = session.editing,immediately ?? editing.brushModel.applyImmediately else { return }
        if hasPlayerPreview {
            let ticket = generation
            finishing = Task { [weak self,weak session] in
                guard let self,let session else { return }
                await applyPlayer(in: session)
                if generation == ticket { finishing = nil }
            }
        }
        else { editing.apply() }
    }

    func supportsPitch(in session: DocumentSession) -> Bool {
        let selected = session.scenePlayer.entity.flatMap { session.scenePlayer.selected == nil ? nil : $0 } ?? session.editing?.selectedEntity
        guard let entity = enabled && selected == original ? candidate ?? selected : selected,
              let objects = session.editing?.exportMaterials?.objects,let appearance = EntityAppearance(entity,models: objects),let root = objects.parts[appearance.layer+(appearance.exactBaby ? "_BABY" : "")] else { return false }
        return ArticulatedModel.anchor(root,name: EntityModelParts.isHorse(entity.data) ? "head_parts" : "head",data: entity.data) != nil
    }

    func applyPlayer(in session: DocumentSession) async {
        let ticket = generation
        await updates.waitUntilIdle()
        guard generation == ticket,!Task.isCancelled,let player,let candidate,let editing = session.editing,
              session.scenePlayer.selected?.id == player.id else { return }
        if !session.players.players.contains(where: { $0.id == player.id }) { await session.players.reload() }
        guard generation == ticket,!Task.isCancelled,session.editing === editing,self.candidate == candidate,
              session.scenePlayer.selected?.id == player.id,session.scenePlayer.selected?.world == player.world,
              session.players.world == player.world,!session.closing,
              session.players.players.contains(where: { $0.id == player.id && $0.world == player.world }) else { return }
        if session.players.chosen != player.id { session.players.choose(player.id) }
        do {
            let source = session.players.text
            let (updated,text) = try await session.players.worker.runCancellable { check in
                guard case .compound(var fields) = try SNBT.decode(source,check: check) else { throw WorldError.invalid("Invalid player data") }
                fields["Pos"] = candidate.data["Pos"]; fields["Rotation"] = candidate.data["Rotation"]
                let updated = NBT.compound(fields)
                return (updated,try SNBT.encode(updated))
            }
            guard generation == ticket,!Task.isCancelled,session.editing === editing,!session.closing,
                  session.players.chosen == player.id,session.players.text == source,session.scenePlayer.selected?.id == player.id else { return }
            session.players.text = text
            session.recordPlayerChange(player: player,before: source,after: text,editing: editing)
            editing.playerPreview = false
            self.player = nil; enabled = false; original = nil; self.candidate = nil
            session.showPlayer(player.replacing(updated))
            await session.waitForPlayerGeometry()
            guard generation == ticket,!Task.isCancelled,session.editing === editing,!session.closing else { return }
            editing.statusModel.message = "Player position updated · Save player writes the profile"
        } catch { editing.statusModel.message = error.localizedDescription }
    }

    func cancel(in session: DocumentSession) {
        let restored = player
        reset()
        if let restored { session.showPlayer(restored) }
    }

    func reset() {
        freeze()
        editing?.playerPreview = false; editing = nil
        player = nil; original = nil; candidate = nil; enabled = false
    }

    func freeze() {
        generation &+= 1
        finishing?.cancel(); finishing = nil
        updates.cancel()
    }

    func waitUntilIdle() async { await updates.waitUntilIdle(); await finishing?.value }

    func savePlayer(in session: DocumentSession) async {
        let ticket = generation
        guard let editing = session.editing,let selected = session.scenePlayer.selected else { return }
        if hasPlayerPreview { await applyPlayer(in: session) }
        guard generation == ticket,!Task.isCancelled,session.editing === editing,!hasPlayerPreview,
              session.scenePlayer.selected?.id == selected.id,session.scenePlayer.selected?.world == selected.world else { return }
        if !session.players.players.contains(where: { $0.id == selected.id }) { await session.players.reload() }
        guard generation == ticket,!Task.isCancelled,session.editing === editing,
              session.scenePlayer.selected?.id == selected.id,session.scenePlayer.selected?.world == selected.world,
              session.players.world == selected.world,!session.closing else { return }
        if session.players.chosen != selected.id { session.players.choose(selected.id) }
        await session.savePlayerData()
        guard generation == ticket,session.editing === editing,!session.closing else { return }
        editing.statusModel.message = session.players.status
    }
}
