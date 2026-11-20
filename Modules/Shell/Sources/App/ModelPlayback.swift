import Concurrency
import Editing
import Formats
import Foundation
import Meshing
import Observation
import QuartzCore
import WorldModel

@MainActor @Observable final class ModelPlayback {
    typealias Clip = EntityAnimationID
    nonisolated static func title(_ clip: Clip, entity: WorldEntity?) -> String {
        EntityAnimationClips.approximate(clip, entity: entity) ? clip.title + " (approximate)" : clip.title
    }
    nonisolated static func idleUnavailableHint(clips: [Clip]) -> String? {
        !clips.contains(.idle) && clips.contains(.walk) ? "In Minecraft this mob stands still. Try Walk." : nil
    }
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
    private var cycleBase = 0.0
    private(set) var speed = 1.0
    private(set) var looping = true
    private(set) var duration = 10.0
    struct HistoryState: Equatable {
        let clip: Clip
        let paused: Bool
        let offset: Double
        let target: Target?
        let speed: Double
        let looping: Bool
        let duration: Double
        let cycleBase: Double
    }
    var historyState: HistoryState {
        HistoryState(clip: clip, paused: paused, offset: offset, target: target, speed: speed, looping: looping, duration: duration, cycleBase: cycleBase)
    }
    func restoreHistory(_ value: HistoryState) {
        preparation.cancel()
        clip = value.clip
        paused = value.paused
        offset = value.offset
        target = value.target
        speed = value.speed
        looping = value.looping
        duration = value.duration
        cycleBase = value.cycleBase
        started = CACurrentMediaTime()
        revision &+= 1
    }
    static let hurtDuration = 0.5

    func select(
        _ clip: Clip, target: Target? = nil, duration: Double? = nil, looping: Bool? = nil, at now: Double = CACurrentMediaTime()
    ) {
        preparation.cancel()
        self.target = clip == .still ? nil : target
        self.clip = clip
        self.duration = max(0.05, duration ?? (clip == .hurt ? Self.hurtDuration : clip == .death ? 1 : 10))
        self.looping = looping ?? (clip == .idle || clip == .walk)
        paused = false
        offset = 0
        cycleBase = 0
        started = now
        revision &+= 1
    }
    func toggle(at now: Double = CACurrentMediaTime()) {
        if !looping, time(at: now) >= cycleBase + duration {
            select(clip, target: target, duration: duration, looping: looping, at: now)
            return
        }
        offset = time(at: now)
        started = now
        paused.toggle()
        revision &+= 1
    }
    func seek(_ value: Double, at now: Double = CACurrentMediaTime()) {
        guard value.isFinite else { return }
        offset = max(0, min(duration, value))
        cycleBase = 0
        started = now
        paused = true
        revision &+= 1
    }
    func time(at now: Double = CACurrentMediaTime()) -> Double {
        let time = offset + (paused ? 0 : max(0, now - started) * speed)
        return clip == .still ? 0 : looping ? time : min(cycleBase + duration, time)
    }
    func setSpeed(_ value: Double, at now: Double = CACurrentMediaTime()) {
        guard [0.25, 0.5, 1, 2].contains(value) else { return }
        offset = time(at: now)
        started = now
        speed = value
        revision &+= 1
    }
    func toggleLoop(at now: Double = CACurrentMediaTime()) {
        offset = time(at: now)
        started = now
        looping.toggle()
        cycleBase = looping ? 0 : (offset / duration).rounded(.down) * duration
        revision &+= 1
    }
    func step(_ ticks: Int, at now: Double = CACurrentMediaTime()) {
        offset = max(0, time(at: now) + Double(ticks) / 20)
        if !looping { offset = min(cycleBase + duration, max(cycleBase, offset)) }
        started = now
        paused = true
        revision &+= 1
    }
    var playing: Bool { isPlaying(at: CACurrentMediaTime()) }
    var position: Double { position(at: CACurrentMediaTime()) }
    func position(at now: Double) -> Double {
        looping ? time(at: now).truncatingRemainder(dividingBy: duration) : max(0, time(at: now) - cycleBase)
    }
    func hurtProgress(at now: Double = CACurrentMediaTime()) -> Float? {
        clip == .death ? 0 : clip == .hurt ? Float(position(at: now) / Self.hurtDuration) : nil
    }
    func hurtKey(in editing: EditingSession) -> Data? {
        clip == .hurt || clip == .death ? entityKey(in: editing) : nil
    }
    func entityKey(in editing: EditingSession) -> Data? {
        guard let target, target.editor == ObjectIdentifier(editing), target.selection == editing.selectionModel.targetVersion else { return nil }
        return target.key
    }
    func isAnimating(in editing: EditingSession, at now: Double = CACurrentMediaTime()) -> Bool {
        guard !paused, entityKey(in: editing) != nil else { return false }
        return isPlaying(at: now)
    }
    func isPlaying(at now: Double) -> Bool {
        !paused && clip != .still && (looping || time(at: now) < cycleBase + duration)
    }
    func modelHurtProgress(in editing: EditingSession, revision: Int, at now: Double) -> Float? {
        guard hurtKey(in: editing) != nil, target?.modelRevision == revision else { return nil }
        return hurtProgress(at: now)
    }
}

extension DocumentSession {
    func selectModelClip(_ clip: ModelPlayback.Clip, modelRevision: Int? = nil) {
        guard let editing else { return }
        let entity = editing.selectedEntity
        let duration = EntityAnimationClips.duration(clip, entity: entity, models: editing.exportMaterials?.objects)
        let looping = EntityAnimationClips.loops(clip, entity: entity, models: editing.exportMaterials?.objects)
        modelPlayback.select(.still, duration: duration, looping: looping)
        guard clip != .still, let entity else { return }
        let version = editing.selectionModel.targetVersion
        let materials = editing.exportMaterials?.identity
        let pool = editing.previewPool
        modelPlayback.preparation.start { [weak self, weak editing] ticket in
            do {
                let key = try await pool.run { try EntityTree.digest(EntityTree.renderNode(entity.data)) }
                guard let self, let editing, self.editing === editing, !editing.retired,
                    modelPlayback.preparation.accepts(ticket), editing.selectionModel.targetVersion == version, editing.exportMaterials?.identity == materials
                else { return }
                modelPlayback.select(
                    clip, target: .init(editor: ObjectIdentifier(editing), selection: version, modelRevision: modelRevision, key: key),
                    duration: duration, looping: looping)
            } catch {
                guard let self, let editing, self.editing === editing, !editing.retired,
                    modelPlayback.preparation.accepts(ticket), editing.selectionModel.targetVersion == version, editing.exportMaterials?.identity == materials
                else { return }
                issues.report("Unable to prepare the animation preview: " + error.localizedDescription)
            }
        }
    }
}
