import Editing
import Document
import Voxel
import Meshing
import MapsCore
import Formats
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
    private weak var previewSession: DocumentSession?
    private var finishing: Task<Void,Never>?
    private var generation: UInt64 = 0
    var pickingLookTarget = false
    private var lookTask: Task<Void,Never>?
    private var lookTicket: UInt64 = 0
    var hasPlayerPreview: Bool { player != nil && candidate != original }

    func activate(_ mode: EntityTransformMode,in session: DocumentSession,entity: WorldEntity? = nil) {
        if enabled,!matchesSelection(in: session) { reset() }
        guard finishing == nil,let editing = session.editing,!editing.busy else { return }
        if enabled,entity == nil || entity == original,pose(in: session) != nil,matchesSelection(in: session) { self.mode = mode; return }
        guard editing.preview == nil else { return }
        let source = entity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity
        guard let source else { return }
        freeze()
        self.mode = mode; enabled = true
        self.editing = editing
        previewSession = session
        original = source; candidate = source
        player = source == session.scenePlayer.entity ? session.scenePlayer.displayed : nil
        editing.placement.freezePlacement()
        if player != nil { session.scenePlayer.selectDisplayed(editing: editing) }
        else { session.scenePlayer.clear(); editing.select(source) }
        editing.statusModel.message = "Drag the object, a move arrow or a rotation control"
    }

    func pose(in session: DocumentSession) -> EntityPose? {
        guard let original,enabled else {
            guard let editing = session.editing,!editing.busy,editing.preview == nil else { return nil }
            return (session.scenePlayer.selectedEntity ?? editing.selectedEntity).map(EntityPose.init)
        }
        guard matchesSelection(in: session) else {
            return (session.scenePlayer.selectedEntity ?? session.editing?.selectedEntity).map(EntityPose.init)
        }
        if player == nil,candidate != original,session.editing?.preview == nil { return session.editing?.selectedEntity.map(EntityPose.init) }
        return candidate.map(EntityPose.init)
    }

    func update(_ pose: EntityPose,in session: DocumentSession) {
        if !enabled || !matchesSelection(in: session) || self.pose(in: session) == nil { activate(.move,in: session) }
        guard finishing == nil,enabled,let original,let editing = session.editing,!editing.busy else { return }
        var pose = pose
        if snap,attachment(in: session) == nil,pose.position != self.pose(in: session)?.position { pose = pose.snappingPosition() }
        do {
            let source = candidate ?? original
            if pose.yaw != EntityPose(source).yaw,!supportsFacing(in: session) { throw WorldError.invalid(facingUnavailableReason) }
            if pose.pitch != EntityPose(source).pitch {
                guard pose.pitch.isFinite else { throw WorldError.invalid("Head tilt must be a finite angle") }
                guard let range = EntityHeadPose.read(source,models: editing.exportMaterials?.objects).range else {
                    throw WorldError.invalid(headTiltUnavailableReason(in: session))
                }
                pose.pitch = max(range.lowerBound,min(range.upperBound,pose.pitch))
            }
            let changed = try EntityTransform.applying(pose,to: source,attachmentPixels: paintingPixels(source,in: session))
            candidate = changed
            if let player {
                editing.playerPreview = changed != original
                guard case .compound(var fields) = player.player else { return }
                fields["Pos"] = changed.data["Pos"]; fields["Rotation"] = changed.data["Rotation"]
                session.showPlayer(player.replacing(.compound(fields)),coalescing: true)
            } else {
                if changed == original { editing.preview = nil; return }
                let plan = EntityTransformPlan(before: original,after: changed,label: "Transform entity")
                _ = try plan.edits()
                editing.preview = .entity(plan)
                editing.statusModel.message = "\(plan.label) preview · Apply or Cancel"
            }
        } catch { editing.fail(error) }
    }

    func attachment(in session: DocumentSession) -> EntityAttachment? {
        selected(in: session).flatMap { try? EntityAttachment.read($0.data) }
    }

    private func matchesSelection(in session: DocumentSession) -> Bool {
        guard enabled,session.editing === editing else { return false }
        if let player {
            return session.scenePlayer.selected?.id == player.id && session.scenePlayer.selected?.world == player.world
        }
        return session.scenePlayer.selected == nil && session.editing?.selectedEntity == original
    }

    private func selected(in session: DocumentSession) -> WorldEntity? {
        let selected = session.scenePlayer.selectedEntity ?? session.editing?.selectedEntity
        guard matchesSelection(in: session) else { return selected }
        if player == nil,candidate != original,session.editing?.preview == nil { return selected }
        return candidate ?? selected
    }

    private func paintingPixels(_ entity: WorldEntity,in session: DocumentSession) -> SIMD2<Int>? {
        guard entity.id == "minecraft:painting" else { return nil }
        let variant = (entity.data["variant"] ?? entity.data["Variant"])?.text ?? "minecraft:kebab"
        guard variant.hasPrefix("minecraft:"),let tile = session.editing?.exportMaterials?.objects?.atlas.tiles["painting/"+String(variant.dropFirst(10))] else { return nil }
        return SIMD2(Int(tile.size.x),Int(tile.size.y))
    }

    func turn(_ axis: BlockAxis,quarters: Int,in session: DocumentSession) {
        if !enabled || !matchesSelection(in: session) || pose(in: session) == nil { activate(.rotate,in: session) }
        guard finishing == nil,enabled,let original,let source = candidate,let editing = session.editing,!editing.busy,
              attachment(in: session)?.axes.contains(axis) == true else { return }
        do {
            var changed = source
            for _ in 0..<((quarters%4+4)%4) {
                changed = try EntityTransform.turned(changed,attachmentPixels: paintingPixels(changed,in: session),vector: BlockTransform(axis: axis,mirror: false).vector)
            }
            candidate = changed
            editing.preview = changed == original ? nil : .entity(EntityTransformPlan(before: original,after: changed,label: "Turn attached entity"))
            finishGesture(in: session)
        } catch { editing.statusModel.message = error.localizedDescription }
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

    var facingUnavailableReason: String { "Body facing is unavailable for End Crystal. Its model's spin does not come from saved yaw." }

    func supportsFacing(in session: DocumentSession) -> Bool {
        guard let entity = selected(in: session) else { return false }
        return entity.id != "minecraft:end_crystal"
    }

    func supportsPitch(in session: DocumentSession) -> Bool {
        headPose(in: session)?.range != nil
    }

    func headPose(in session: DocumentSession,entity: WorldEntity? = nil) -> EntityHeadPose? {
        guard pose(in: session) != nil,let entity = entity ?? selected(in: session) else { return nil }
        return EntityHeadPose.read(entity,models: session.editing?.exportMaterials?.objects)
    }

    func lookOrigin(in session: DocumentSession) -> SIMD3<Double>? { headPose(in: session)?.origin }

    func headTiltUnavailableReason(in session: DocumentSession) -> String {
        guard let capability = headPose(in: session) else { return "Finish the current preview or select a creature to edit its head tilt." }
        guard case .unavailable(let reason) = capability else { return "Head tilt is available." }
        switch reason {
        case .model: return "Head tilt requires a supported model for the selected client."
        case .joint: return "This model has no independent head joint."
        case .attachment: return "Attached objects use their mounting directions."
        case .armorStand: return "Armor stand head angles use its saved Pose fields."
        case .flightHistory: return "The dragon's head follows its flight history and saved phase. It has no independent saved head tilt."
        case .bodyPitch: return "This model uses body pitch rather than independent head tilt."
        case .multipleHeads: return "This model uses separate head joints; independent head editing is not supported."
        case .nativeAnimation: return "The native model has no independently adjustable saved head tilt."
        case .savedPose: return "The saved pose fixes this creature's head angle."
        case .sleeping: return "Sleeping creatures lie in their bed pose. Edit the saved Rotation to tilt the head."
        }
    }

    func headTiltDetail(in session: DocumentSession) -> String {
        guard let range = headPose(in: session)?.range else { return headTiltUnavailableReason(in: session) }
        return "Set head tilt from \(range.lowerBound.formatted(.number.precision(.fractionLength(0...1))))° to \(range.upperBound.formatted(.number.precision(.fractionLength(0...1))))°. Return finishes one undoable turn."
    }

    func look(at point: SIMD3<Double>,in session: DocumentSession) {
        guard var pose = pose(in: session),let entity = selected(in: session) else { return }
        guard let angles = EntityHeadPose.aim(entity,models: session.editing?.exportMaterials?.objects,to: point) else {
            session.editing?.fail(WorldError.invalid("This head cannot point at the target from its current pose"))
            return
        }
        pose.yaw = angles.x; pose.pitch = angles.y
        update(pose,in: session); finishGesture(in: session)
    }

    func pickLookTarget(_ ray: BlockRay,in session: DocumentSession) -> Bool {
        guard pickingLookTarget,let editing = session.editing else { return false }
        pickingLookTarget = false
        let selection = editing.selectionModel.targetVersion
        lookTask?.cancel()
        lookTicket &+= 1
        let ticket = lookTicket
        lookTask = Task { [weak self,weak session,weak editing] in
            guard let self,let session,let editing else { return }
            defer { if ticket == lookTicket { lookTask = nil } }
            do {
                let target = try await ray.target { try await editing.document.column($0) }
                guard !Task.isCancelled,ticket == lookTicket,session.editing === editing,editing.selectionModel.targetVersion == selection else { return }
                switch target {
                case .block(let hit): look(at: hit.position.vector+0.5,in: session)
                case .entity(let entity): look(at: entity.position+SIMD3(0,0.5,0),in: session)
                case nil: editing.statusModel.message = "No target within 512 blocks; move closer"
                }
            } catch { if !Task.isCancelled { editing.statusModel.message = error.localizedDescription } }
        }
        return true
    }

    @discardableResult func cancelLookTarget() -> Bool {
        let active = pickingLookTarget || lookTask != nil
        lookTicket &+= 1
        pickingLookTarget = false; lookTask?.cancel(); lookTask = nil
        return active
    }

    func checkpoint(in session: DocumentSession) -> () -> Void {
        let original = original,candidate = candidate,player = player,enabled = enabled,mode = mode,displayed = session.scenePlayer.displayed,playerPreview = session.editing?.playerPreview ?? false
        return { [weak self,weak session] in
            guard let self,let session else { return }
            freeze(); self.original = original; self.candidate = candidate; self.player = player; self.enabled = enabled; self.mode = mode
            editing = session.editing; previewSession = session
            editing?.playerPreview = playerPreview
            if let displayed,player != nil { session.showPlayer(displayed) }
        }
    }

    func applyPlayer(in session: DocumentSession) async {
        let ticket = generation
        guard generation == ticket,!Task.isCancelled,let player,let candidate,let editing = session.editing,
              session.scenePlayer.selected?.id == player.id else { return }
        await session.players.loadIfNeeded()
        let loaded = await session.players.choose(player.id)
        guard generation == ticket,!Task.isCancelled,session.editing === editing,self.candidate == candidate,
              session.scenePlayer.selected?.id == player.id,session.scenePlayer.selected?.world == player.world,
              session.players.world == player.world,!session.closing,
              loaded,session.players.selected?.id == player.id else { return }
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
            await session.recordPlayerChange(player: player,before: source,after: text,editing: editing)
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
        cancelLookTarget()
        freeze()
        editing?.playerPreview = false; editing = nil
        previewSession = nil
        player = nil; original = nil; candidate = nil; enabled = false
    }

    func freeze() {
        generation &+= 1
        finishing?.cancel(); finishing = nil
    }

    func waitUntilIdle() async {
        let session = previewSession
        await session?.waitForPlayerGeometry(); await finishing?.value
    }

    func savePlayer(in session: DocumentSession) async {
        let ticket = generation
        guard let editing = session.editing,let selected = session.scenePlayer.selected else { return }
        if hasPlayerPreview { await applyPlayer(in: session) }
        guard generation == ticket,!Task.isCancelled,session.editing === editing,!hasPlayerPreview,
              session.scenePlayer.selected?.id == selected.id,session.scenePlayer.selected?.world == selected.world else { return }
        await session.players.loadIfNeeded()
        let loaded = await session.players.choose(selected.id)
        guard generation == ticket,!Task.isCancelled,session.editing === editing,
              session.scenePlayer.selected?.id == selected.id,session.scenePlayer.selected?.world == selected.world,
              session.players.world == selected.world,!session.closing,loaded else { return }
        await session.savePlayerData()
        guard generation == ticket,session.editing === editing,!session.closing else { return }
        editing.statusModel.message = session.players.status
    }
}
