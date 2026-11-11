import Concurrency
import Editing
import Formats
import Foundation
import Observation
import QuartzCore

@MainActor @Observable final class ModelPlayback {
    enum Clip: String { case still, idle, hurt }
    private(set) var clip = Clip.still
    private(set) var paused = false
    private(set) var revision = 0
    struct Target: Equatable {
        let editor: ObjectIdentifier
        let selection: UInt64
        let modelRevision: Int?
        let key: Data
    }
    private(set) var target: Target?
    let preparation = LatestTask()
    private var started = CACurrentMediaTime()
    private var offset = 0.0
    static let hurtDuration = 0.5

    func select(_ clip: Clip, target: Target? = nil, at now: Double = CACurrentMediaTime()) {
        preparation.cancel()
        self.target = clip == .hurt ? target : nil
        self.clip = clip
        paused = false
        offset = 0
        started = now
        revision &+= 1
    }
    func toggle(at now: Double = CACurrentMediaTime()) {
        if clip == .hurt, time(at: now) >= Self.hurtDuration {
            select(.hurt, target: target, at: now)
            return
        }
        offset = time(at: now)
        started = now
        paused.toggle()
        revision &+= 1
    }
    func seek(_ value: Double, at now: Double = CACurrentMediaTime()) {
        guard value.isFinite else { return }
        offset = max(0, clip == .hurt ? min(Self.hurtDuration, value) : min(10, value))
        started = now
        paused = true
        revision &+= 1
    }
    func time(at now: Double = CACurrentMediaTime()) -> Double {
        let time = offset + (paused ? 0 : max(0, now - started))
        return clip == .still ? 0 : clip == .hurt ? min(Self.hurtDuration, time) : time
    }
    func hurtProgress(at now: Double = CACurrentMediaTime()) -> Float? {
        clip == .hurt ? Float(time(at: now) / Self.hurtDuration) : nil
    }
    func hurtKey(in editing: EditingSession) -> Data? {
        guard clip == .hurt, let target, target.editor == ObjectIdentifier(editing), target.selection == editing.selectionModel.targetVersion else {
            return nil
        }
        return target.key
    }
    func modelHurtProgress(in editing: EditingSession, revision: Int, at now: Double) -> Float? {
        guard hurtKey(in: editing) != nil, target?.modelRevision == revision else { return nil }
        return hurtProgress(at: now)
    }
}

extension DocumentSession {
    func selectModelClip(_ clip: ModelPlayback.Clip, modelRevision: Int? = nil) {
        modelPlayback.select(clip == .hurt || editing?.selectedEntity == nil ? .still : clip)
        guard clip == .hurt, let editing, let entity = editing.selectedEntity else { return }
        let version = editing.selectionModel.targetVersion
        let pool = editing.previewPool
        modelPlayback.preparation.start { [weak self, weak editing] ticket in
            do {
                let key = try await pool.run { try EntityTree.digest(EntityTree.renderNode(entity.data)) }
                guard let self, let editing, self.editing === editing, !editing.retired,
                    modelPlayback.preparation.accepts(ticket), editing.selectionModel.targetVersion == version
                else { return }
                modelPlayback.select(.hurt, target: .init(editor: ObjectIdentifier(editing), selection: version, modelRevision: modelRevision, key: key))
            } catch {
                guard let self, let editing, self.editing === editing, !editing.retired,
                    modelPlayback.preparation.accepts(ticket), editing.selectionModel.targetVersion == version
                else { return }
                issues.report("Unable to prepare the Hurt preview: " + error.localizedDescription)
            }
        }
    }
}
