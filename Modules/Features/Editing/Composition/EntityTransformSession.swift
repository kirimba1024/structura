import Document
import Editing
import Formats
import Foundation
import MapsCore
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor final class EntityTransformSession {
    var enabled = false
    var snap = false
    private(set) var original: WorldEntity?
    private(set) var candidate: WorldEntity?
    private var player: PlayerData?
    private weak var editing: EditingSession?
    private weak var previewSession: DocumentSession?
    private var finishing: Task<Void, Never>?
    private var generation: UInt64 = 0
    var pickingLookTarget = false
    private var lookTask: Task<Void, Never>?
    private var lookTicket: UInt64 = 0
    @ObservationIgnored private var cachedHeadPose: (entity: WorldEntity, materials: UUID?, pose: EntityHeadPose)?
    var hasPlayerPreview: Bool { player != nil && candidate != original }
    var running: Bool { finishing != nil }
    struct HistoryState: Equatable {
        let original: WorldEntity?
        let candidate: WorldEntity?
        let player: String?
        let enabled: Bool
        let pickingLookTarget: Bool
        let restore: () -> Void
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.original == rhs.original && lhs.candidate == rhs.candidate && lhs.player == rhs.player && lhs.enabled == rhs.enabled
                && lhs.pickingLookTarget == rhs.pickingLookTarget
        }
    }
    func historyState(in session: DocumentSession) -> HistoryState {
        HistoryState(
            original: original, candidate: candidate, player: player?.id, enabled: enabled, pickingLookTarget: pickingLookTarget,
            restore: checkpoint(in: session))
    }

    @discardableResult func activate(in session: DocumentSession, entity: WorldEntity? = nil) -> Bool {
        guard finishing == nil, let editing = session.editing, !editing.busy,
            let source = entity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity
        else { return false }
        let targetPlayer = source == session.scenePlayer.entity ? session.scenePlayer.displayed : nil
        if targetPlayer?.canSave == false {
            editing.statusModel.showActionError("This player profile is read-only for its DataVersion")
            return false
        }
        if enabled, !matchesSelection(in: session) { reset() }
        if enabled, entity == nil || entity == original || targetPlayer != nil && player != nil {
            return true
        }
        guard editing.preview == nil, !editing.playerPreview else {
            editing.statusModel.message = "Apply or cancel the current preview first"
            return false
        }
        if targetPlayer != nil {
            session.scenePlayer.selectDisplayed(editing: editing)
        } else {
            guard source.id != "minecraft:player", editing.selectedEntity == source || editing.select(source) else { return false }
            session.scenePlayer.clear()
        }
        freeze()
        enabled = true
        self.editing = editing
        previewSession = session
        original = source
        candidate = source
        player = targetPlayer
        editing.placement.freezePlacement()
        editing.statusModel.message = "Drag the object, a move arrow or a rotation control"
        return true
    }

    func pose(in session: DocumentSession) -> EntityPose? {
        if session.scenePlayer.selected?.canSave == false { return nil }
        if let entity = placedEntity(in: session) { return EntityPose(entity) }
        guard let original, enabled else {
            guard let editing = session.editing, !editing.busy, editing.preview == nil else { return nil }
            return (session.scenePlayer.selectedEntity ?? editing.selectedEntity).map(EntityPose.init)
        }
        guard matchesSelection(in: session) else {
            return (session.scenePlayer.selectedEntity ?? session.editing?.selectedEntity).map(EntityPose.init)
        }
        if player == nil, candidate != original, session.editing?.preview == nil { return session.editing?.selectedEntity.map(EntityPose.init) }
        return candidate.map(EntityPose.init)
    }

    @discardableResult func update(_ pose: EntityPose, in session: DocumentSession, snappingAlong axis: BlockAxis? = nil, continuousMove: Bool = false) -> Bool
    {
        if let entity = placedEntity(in: session), let editing = session.editing {
            do {
                try editing.updateEntityPlacement(transformed(pose, from: entity, in: session, snappingAlong: axis))
                return true
            } catch {
                editing.fail(error)
                return false
            }
        }
        guard activate(in: session), let original, let editing = session.editing else { return false }
        do {
            let source = player == nil && editing.preview == nil ? original : candidate ?? original
            let changed = try transformed(pose, from: source, in: session, snappingAlong: axis)
            if changed == source { return true }
            if let player {
                guard case .compound(var fields) = player.player else { return false }
                fields["Pos"] = changed.data["Pos"]
                fields["Rotation"] = changed.data["Rotation"]
                candidate = changed
                editing.playerPreview = changed != original
                session.showPlayer(player.replacing(.compound(fields)), coalescing: true)
            } else if changed == original {
                candidate = changed
                editing.replacePreview(nil, accepting: nil)
            } else {
                let plan = EntityTransformPlan(before: original, after: changed, label: "Transform entity")
                _ = try plan.edits()
                candidate = changed
                if !continuousMove || !editing.showEntityMotion(plan) { editing.replacePreview(.entity(plan), accepting: editing.previewDataInput) }
                editing.statusModel.message = "\(plan.label) preview · Apply or Cancel"
            }
            return true
        } catch {
            editing.fail(error)
            return false
        }
    }

    private func transformed(_ pose: EntityPose, from source: WorldEntity, in session: DocumentSession, snappingAlong axis: BlockAxis?) throws -> WorldEntity {
        var pose = pose
        let before = EntityPose(source)
        if snap, attachment(in: session) == nil, pose.position != before.position { pose = pose.snappingPosition(along: axis) }
        if pose.yaw != before.yaw, !supportsFacing(in: session) { throw WorldError.invalid(facingUnavailableReason) }
        if pose.pitch != before.pitch {
            guard pose.pitch.isFinite else { throw WorldError.invalid("Head tilt must be a finite angle") }
            guard let range = EntityHeadPose.read(source, models: session.editing?.exportMaterials?.objects).range else {
                throw WorldError.invalid(headTiltUnavailableReason(in: session))
            }
            pose.pitch = max(range.lowerBound, min(range.upperBound, pose.pitch))
        }
        return try EntityTransform.applying(pose, to: source, attachmentPixels: paintingPixels(source, in: session))
    }

    private func placedEntity(in session: DocumentSession) -> WorldEntity? {
        guard let editing = session.editing, !editing.busy, let plan = editing.preview?.placement,
            plan.isEntityOnly, plan.clipboard.entities?.count == 1
        else { return nil }
        return editing.preview?.displayedEntity
    }

    func attachment(in session: DocumentSession) -> EntityAttachment? {
        selected(in: session).flatMap { try? EntityAttachment.read($0.data) }
    }

    private func matchesSelection(in session: DocumentSession) -> Bool {
        guard enabled, session.editing === editing else { return false }
        if let player {
            guard session.scenePlayer.selected?.id == player.id, session.scenePlayer.selected?.world == player.world else { return false }
            guard let current = session.players.acceptedData(for: player.id)?.player else { return true }
            return current.player["Pos"] == player.player["Pos"] && current.player["Rotation"] == player.player["Rotation"]
                && current.dimension == player.dimension
        }
        return session.scenePlayer.selected == nil && session.editing?.selectedEntity == original
    }

    private func selected(in session: DocumentSession) -> WorldEntity? {
        if let entity = placedEntity(in: session) { return entity }
        let selected = session.scenePlayer.selectedEntity ?? session.editing?.selectedEntity
        guard matchesSelection(in: session) else { return selected }
        if player == nil, candidate != original, session.editing?.preview == nil { return selected }
        return candidate ?? selected
    }

    private func paintingPixels(_ entity: WorldEntity, in session: DocumentSession) -> SIMD2<Int>? {
        guard entity.id == "minecraft:painting" else { return nil }
        let variant = (entity.data["variant"] ?? entity.data["Variant"])?.text ?? "minecraft:kebab"
        guard variant.hasPrefix("minecraft:"), let tile = session.editing?.exportMaterials?.objects?.atlas.tiles["painting/" + String(variant.dropFirst(10))]
        else { return nil }
        return SIMD2(Int(tile.size.x), Int(tile.size.y))
    }

    func turn(_ axis: BlockAxis, quarters: Int, in session: DocumentSession) {
        if var entity = placedEntity(in: session), let editing = session.editing {
            guard attachment(in: session)?.axes.contains(axis) == true else { return }
            do {
                for _ in 0..<((quarters % 4 + 4) % 4) {
                    entity = try EntityTransform.turned(
                        entity, attachmentPixels: paintingPixels(entity, in: session), vector: BlockTransform(axis: axis, mirror: false).vector)
                }
                try editing.updateEntityPlacement(entity)
            } catch {
                if !(error is CancellationError) { editing.fail(error, "Unable to turn attached entity") }
            }
            return
        }
        guard activate(in: session), let original, let source = candidate, let editing = session.editing,
            attachment(in: session)?.axes.contains(axis) == true
        else { return }
        do {
            var changed = source
            for _ in 0..<((quarters % 4 + 4) % 4) {
                changed = try EntityTransform.turned(
                    changed, attachmentPixels: paintingPixels(changed, in: session), vector: BlockTransform(axis: axis, mirror: false).vector)
            }
            candidate = changed
            editing.replacePreview(
                changed == original ? nil : .entity(EntityTransformPlan(before: original, after: changed, label: "Turn attached entity")),
                accepting: editing.previewDataInput)
            finishGesture(in: session)
        } catch {
            if !(error is CancellationError) { editing.fail(error, "Unable to turn attached entity") }
        }
    }

    func finishGesture(in session: DocumentSession, immediately: Bool? = nil) {
        guard placedEntity(in: session) == nil else { return }
        guard finishing == nil, candidate != original, let editing = session.editing else { return }
        editing.finishEntityMotion()
        guard immediately ?? editing.brushModel.applyImmediately else { return }
        if hasPlayerPreview {
            let ticket = generation
            finishing = Task { [weak self, weak session] in
                guard let self, let session else { return }
                await applyPlayer(in: session)
                if generation == ticket { finishing = nil }
            }
        } else {
            editing.apply()
        }
    }

    var facingUnavailableReason: String { "Body facing is unavailable for End Crystal. Its model's spin does not come from saved yaw." }

    func supportsFacing(in session: DocumentSession) -> Bool {
        guard let entity = selected(in: session) else { return false }
        return entity.id != "minecraft:end_crystal"
    }

    func supportsPitch(in session: DocumentSession) -> Bool {
        headPose(in: session)?.range != nil
    }

    func headPose(in session: DocumentSession, entity: WorldEntity? = nil) -> EntityHeadPose? {
        guard pose(in: session) != nil, let entity = entity ?? selected(in: session) else { return nil }
        let materials = session.editing?.exportMaterials
        if let cachedHeadPose, cachedHeadPose.entity == entity, cachedHeadPose.materials == materials?.identity { return cachedHeadPose.pose }
        let result = EntityHeadPose.read(entity, models: materials?.objects)
        cachedHeadPose = (entity, materials?.identity, result)
        return result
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
        case .modelPose: return "The native model has no independently adjustable saved head tilt."
        case .savedPose: return "The saved pose fixes this creature's head angle."
        case .sleeping: return "Sleeping creatures lie in their bed pose. Edit the saved Rotation to tilt the head."
        }
    }

    var facingDetail: String {
        "Turn around world Y. A full turn is 360°. 0° faces south, 90° west, 180° north and −90° east. Return finishes one undoable turn."
    }

    func headTiltDetail(in session: DocumentSession) -> String {
        guard let range = headPose(in: session)?.range else { return headTiltUnavailableReason(in: session) }
        return
            "Set head tilt from \(range.lowerBound.formatted(.number.precision(.fractionLength(0...1))))° to \(range.upperBound.formatted(.number.precision(.fractionLength(0...1))))°. Return finishes one undoable turn."
    }

    func look(at point: SIMD3<Double>, in session: DocumentSession) {
        guard var pose = pose(in: session), let entity = selected(in: session) else { return }
        guard let angles = EntityHeadPose.aim(entity, models: session.editing?.exportMaterials?.objects, to: point) else {
            session.editing?.fail(WorldError.invalid("This head cannot point at the target from its current pose"))
            return
        }
        pose.yaw = angles.x
        pose.pitch = angles.y
        update(pose, in: session)
        finishGesture(in: session)
    }

    func pickLookTarget(_ ray: BlockRay, in session: DocumentSession) -> Bool {
        guard pickingLookTarget, let editing = session.editing, !session.closing, !editing.retired else { return false }
        pickingLookTarget = false
        let selection = editing.selectionModel.targetVersion
        lookTask?.cancel()
        lookTicket &+= 1
        let ticket = lookTicket
        lookTask = Task { [weak self, weak session, weak editing] in
            guard let self, let session, let editing else { return }
            defer { if ticket == lookTicket { lookTask = nil } }
            do {
                let target = try await ray.target { try await editing.document.column($0) }
                guard !Task.isCancelled, ticket == lookTicket, session.editing === editing, !session.closing, !editing.retired,
                    editing.selectionModel.targetVersion == selection
                else { return }
                switch target {
                case .block(let hit): look(at: hit.position.vector + 0.5, in: session)
                case .entity(let entity): look(at: entity.position + SIMD3(0, 0.5, 0), in: session)
                case nil: editing.statusModel.message = "No target within 512 blocks; move closer"
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), ticket == lookTicket, session.editing === editing,
                    !session.closing, !editing.retired, editing.selectionModel.targetVersion == selection
                else { return }
                editing.fail(error, "Unable to inspect look target")
            }
        }
        return true
    }

    @discardableResult func cancelLookTarget() -> Bool {
        let active = pickingLookTarget || lookTask != nil
        lookTicket &+= 1
        pickingLookTarget = false
        lookTask?.cancel()
        lookTask = nil
        return active
    }

    func checkpoint(in session: DocumentSession) -> () -> Void {
        let original = original
        let candidate = candidate
        let player = player
        let enabled = enabled
        let pickingLookTarget = pickingLookTarget
        let displayed = session.scenePlayer.displayed
        let playerPreview = session.editing?.playerPreview ?? false
        return { [weak self, weak session] in
            guard let self, let session else { return }
            freeze()
            cancelLookTarget()
            self.original = original
            self.candidate = candidate
            self.player = player
            self.enabled = enabled
            self.pickingLookTarget = pickingLookTarget
            editing = session.editing
            previewSession = session
            editing?.playerPreview = playerPreview
            if let displayed, player != nil { session.showPlayer(displayed) }
        }
    }

    func applyPlayer(in session: DocumentSession) async {
        let ticket = generation
        guard generation == ticket, !Task.isCancelled, let player, let candidate, let editing = session.editing,
            session.scenePlayer.selected?.id == player.id
        else { return }
        await session.players.loadIfNeeded()
        let loaded = await session.players.choose(player.id)
        guard generation == ticket, !Task.isCancelled, session.editing === editing, self.candidate == candidate,
            session.scenePlayer.selected?.id == player.id, session.scenePlayer.selected?.world == player.world,
            session.players.world == player.world, !session.closing,
            loaded, session.players.selected?.id == player.id
        else { return }
        let source = session.players.text
        do {
            let change = try await session.players.applyTransform(for: player.id, expected: player, candidate: candidate) { [weak self, weak session] in
                guard let self, let session else { return false }
                return generation == ticket && session.editing === editing && !session.closing && self.candidate == candidate
                    && session.scenePlayer.selected?.id == player.id
            }
            guard generation == ticket, !Task.isCancelled, session.editing === editing, !session.closing else { return }
            await session.recordPlayerChange(
                player: change.player, before: change.before, after: change.after, editing: editing, beforeValue: change.beforeValue)
            let updated = change.player.player
            editing.playerPreview = false
            self.player = nil
            enabled = false
            original = nil
            self.candidate = nil
            session.showPlayer(player.replacing(updated))
            await session.waitForPlayerGeometry()
            guard generation == ticket, !Task.isCancelled, session.editing === editing, !session.closing else { return }
            editing.statusModel.message = "Player position updated · Save player writes the profile"
        } catch {
            guard generation == ticket, !Task.isCancelled, !(error is CancellationError), session.editing === editing,
                !session.closing, !editing.retired, session.players.chosen == player.id, session.players.text.utf8.elementsEqual(source.utf8),
                session.scenePlayer.selected?.id == player.id, session.scenePlayer.selected?.world == player.world
            else { return }
            editing.fail(error, "Unable to move player")
        }
    }

    func cancel(in session: DocumentSession) {
        let restored = player
        reset()
        if let restored { session.showPlayer(restored) }
    }

    func reset() {
        cancelLookTarget()
        freeze()
        editing?.playerPreview = false
        editing = nil
        previewSession = nil
        player = nil
        original = nil
        candidate = nil
        enabled = false
    }

    func freeze() {
        generation &+= 1
        finishing?.cancel()
        finishing = nil
    }

    func waitUntilIdle() async {
        await lookTask?.value
        let session = previewSession
        await session?.waitForPlayerGeometry()
        await finishing?.value
    }

    func savePlayer(in session: DocumentSession) async {
        let ticket = generation
        guard let editing = session.editing, let selected = session.scenePlayer.selected else { return }
        if hasPlayerPreview { await applyPlayer(in: session) }
        guard generation == ticket, !Task.isCancelled, session.editing === editing, !hasPlayerPreview,
            session.scenePlayer.selected?.id == selected.id, session.scenePlayer.selected?.world == selected.world
        else { return }
        await session.players.loadIfNeeded()
        let loaded = await session.players.choose(selected.id)
        guard generation == ticket, !Task.isCancelled, session.editing === editing,
            session.scenePlayer.selected?.id == selected.id, session.scenePlayer.selected?.world == selected.world,
            session.players.world == selected.world, !session.closing, loaded
        else { return }
        await session.savePlayerData()
        guard generation == ticket, session.editing === editing, !session.closing else { return }
        editing.statusModel.message = session.players.status
    }
}
