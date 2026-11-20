import Assets
import Concurrency
import Editing
import Formats
import Foundation
import Meshing
import Observation
import Rendering
import WorldModel

@MainActor @Observable final class SceneEntityAnimation {
    struct Request: Hashable {
        let editor: ObjectIdentifier
        let selection: UInt64
        let revision: UInt64
        let materials: UUID?
        @MainActor init(_ editing: EditingSession) {
            editor = ObjectIdentifier(editing)
            selection = editing.selectionModel.targetVersion
            revision = editing.documentRevision
            materials = editing.exportMaterials?.identity
        }
    }

    private(set) var request: Request?
    private(set) var target: ModelPlayback.Target?
    private(set) var ready: AnimatedSceneEntity?
    private(set) var failure: String?
    let work = LatestTask()

    func prepare(in session: DocumentSession) {
        guard let editing = session.editing else {
            reset()
            return
        }
        let request = Request(editing)
        guard self.request != request else { return }
        reset()
        self.request = request
        guard session.scenePlayer.selected == nil, let entity = editing.selectedEntity, let materials = editing.exportMaterials,
            let models = materials.objects, let renderer = session.renderer
        else { return }
        let pool = editing.previewPool
        let document = editing.document
        work.start { [weak self, weak session, weak editing] ticket in
            guard let self else { return }
            do {
                let address = try EntityTree.block(entity.data).column
                guard var column = try await document.column(address) else { throw WorldError.invalid("The selected entity's chunk is unavailable") }
                column.entities = [entity]
                let source = column
                let packet = try await pool.runCancellable { check in
                    let empty = TerrainPacket(
                        address: address, opaque: [], translucent: [], minimumY: Int(floor(entity.position.y)), maximumY: Int(ceil(entity.position.y)) + 1,
                        sourceFingerprint: 0, approximateStates: [])
                    let packet = try ObjectMesher(library: models, materials: materials).attach(
                        to: empty, column: source, cells: [], animate: true, check: check)
                    guard packet.objects.count <= SceneObjects.faceLimit else {
                        throw WorldError.invalid("The selected entity exceeds the animation preview budget")
                    }
                    return packet
                }
                guard accepts(ticket, request: request, session: session, editing: editing) else { return }
                let key = try await pool.run { try EntityTree.digest(EntityTree.renderNode(entity.data)) }
                let terrain = packet.motions.isEmpty ? nil : try await renderer.prepareIsolation([packet])
                guard accepts(ticket, request: request, session: session, editing: editing) else { return }
                target = .init(editor: request.editor, selection: request.selection, modelRevision: nil, key: key)
                ready = terrain.map { AnimatedSceneEntity(key: key, terrain: $0) }
            } catch is CancellationError {
            } catch {
                guard accepts(ticket, request: request, session: session, editing: editing) else { return }
                failure = error.localizedDescription
                session?.issues.report("Unable to prepare the entity animation: " + error.localizedDescription)
            }
        }
    }

    private func accepts(_ ticket: LatestTask.Ticket, request: Request, session: DocumentSession?, editing: EditingSession?) -> Bool {
        guard let session, let editing else { return false }
        return work.accepts(ticket) && session.editing === editing && !editing.retired && self.request == request && Request(editing) == request
    }

    func animation(in editing: EditingSession, playback: ModelPlayback) -> AnimatedSceneEntity? {
        guard request == Request(editing), editing.preview == nil, !editing.busy, playback.clip != .still, playback.clip != .hurt,
            playback.target?.editor == target?.editor, playback.target?.selection == target?.selection, playback.entityKey(in: editing) == target?.key
        else { return nil }
        return ready
    }

    func reset() {
        work.cancel()
        request = nil
        target = nil
        ready = nil
        failure = nil
    }
}

extension ModelPlayback {
    static func clips(entity: WorldEntity?, animationReady: Bool, reduceMotion: Bool, models: ObjectModels? = nil) -> [Clip] {
        guard !reduceMotion, let entity else { return [.still] }
        if let models {
            return EntityAnimationClips.available(entity, models: models).filter { $0 == .still || $0 == .hurt || animationReady }
        }
        let knowledge = ResourceKnowledge.entity(entity)
        let hurt = knowledge.health != nil || knowledge.maximumHealth != nil
        return [.still] + (animationReady ? [.idle] : []) + (hurt ? [.hurt] : [])
    }
}

extension DocumentSession {
    func selectSceneEntityClip(_ clip: ModelPlayback.Clip) {
        guard canChangeEditorMode, let editing, editing.preview == nil, !editing.busy, sceneAnimation.request == SceneEntityAnimation.Request(editing),
            let target = sceneAnimation.target,
            ModelPlayback.clips(
                entity: editing.selectedEntity, animationReady: sceneAnimation.ready != nil, reduceMotion: false, models: editing.exportMaterials?.objects
            ).contains(clip)
        else { return }
        modelPlayback.select(
            clip, target: target,
            duration: EntityAnimationClips.duration(clip, entity: editing.selectedEntity, models: editing.exportMaterials?.objects),
            looping: EntityAnimationClips.loops(clip, entity: editing.selectedEntity, models: editing.exportMaterials?.objects))
    }
}
