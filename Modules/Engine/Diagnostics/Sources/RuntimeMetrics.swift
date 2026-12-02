import Foundation

package enum FrameStage: String, CaseIterable, Codable, Sendable {
    case input, simulation, hover, gizmo, queue, prepare, cull, terrain, objects, preview, sky, clouds, weather, overlays, submit, effects
    package var index: Int {
        switch self {
        case .input: 0
        case .simulation: 1
        case .hover: 2
        case .gizmo: 3
        case .queue: 4
        case .prepare: 5
        case .cull: 6
        case .terrain: 7
        case .objects: 8
        case .preview: 9
        case .sky: 10
        case .clouds: 11
        case .weather: 12
        case .overlays: 13
        case .submit: 14
        case .effects: 15
        }
    }
}

package struct FrameContext: Equatable, Codable, Sendable {
    package var lighting: String
    package var savedLight: Bool
    package var weather: String
    package var clouds: Bool
    package var width: Int
    package var height: Int
    package var dayTime: Int?
    package var visibleWidth: Int?
    package var terrainPath: String?
    package var scene: String?
    package var isolationReady: Bool?
    package var presentation: String?
    package var activity: String?
    package var targetFPS: Float?
    package var primary: Bool?
    var requestedPeriodMilliseconds: Double? { targetFPS.flatMap { $0.isFinite && $0 > 0 ? 1000 / Double($0) : nil } }
    var frameBudget: Double { requestedPeriodMilliseconds ?? 16.67 }
    var hitchThreshold: Double { requestedPeriodMilliseconds.map { max(25, $0 * 1.5) } ?? 25 }
    package init(
        lighting: String, savedLight: Bool, weather: String, clouds: Bool, width: Int, height: Int, dayTime: Int? = nil, visibleWidth: Int? = nil,
        terrainPath: String? = nil, scene: String? = nil, isolationReady: Bool? = nil, presentation: String? = nil,
        activity: String? = nil, targetFPS: Float? = nil, primary: Bool? = nil
    ) {
        self.lighting = lighting
        self.savedLight = savedLight
        self.weather = weather
        self.clouds = clouds
        self.width = width
        self.height = height
        self.dayTime = dayTime
        self.visibleWidth = visibleWidth
        self.terrainPath = terrainPath
        self.scene = scene
        self.isolationReady = isolationReady
        self.presentation = presentation
        self.activity = activity
        self.targetFPS = targetFPS.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.primary = primary
    }
}

package struct FrameTiming: Codable, Sendable {
    package fileprivate(set) var callbackAt: Double?
    package fileprivate(set) var requestedAt: Double?
    package fileprivate(set) var encodingStartedAt: Double?
    package fileprivate(set) var submissionDeadline: Double?
    package fileprivate(set) var targetPresentationAt: Double?
    package fileprivate(set) var commitStartedAt: Double?
    package fileprivate(set) var commitFinishedAt: Double?
    package fileprivate(set) var gpuStartedAt: Double?
    package fileprivate(set) var gpuFinishedAt: Double?
    package fileprivate(set) var completionCallbackAt: Double?
    package fileprivate(set) var completionRecordedAt: Double?
    package fileprivate(set) var presentedAt: Double?
    package init(
        callbackAt: Double? = nil, requestedAt: Double? = nil, encodingStartedAt: Double? = nil, submissionDeadline: Double? = nil,
        targetPresentationAt: Double? = nil
    ) {
        func valid(_ time: Double?) -> Double? { time.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        self.callbackAt = valid(callbackAt)
        self.requestedAt = valid(requestedAt)
        self.encodingStartedAt = valid(encodingStartedAt)
        self.submissionDeadline = valid(submissionDeadline)
        self.targetPresentationAt = valid(targetPresentationAt)
    }
}

package struct RuntimeFrame: Codable, Sendable {
    package fileprivate(set) var id: UInt64?
    package var at: Double
    package let context: FrameContext
    package var presentationID: UUID?
    package var requestedDocumentRevision: UInt64?
    package var installedDocumentRevision: UInt64?
    package var pendingTerrainColumns: Int?
    package var previewGeneration: UInt64?
    package var previewHasPreparedEdit: Bool?
    package var acceptedPreviewRevision: UInt64?
    package var stages = SIMD16<Double>(repeating: 0)
    package var gpu: Double?
    package var encodingCPU: Double?
    package var transparencySortCPU: Double?
    package var visibleColumns = 0
    package var drawCalls = 0
    package var quads = 0
    package var cloudCells = 0
    package var weatherColumns = 0
    package var missingLightColumns = 0
    package var effectEmitters = 0
    package var camera = SIMD3<Double>.zero
    package var cameraForward = SIMD3<Float>.zero
    package var requestInterval: Double?
    package var deadlineLateness: Double?
    package var timing: FrameTiming?
    package init(at: Double, context: FrameContext) {
        self.at = at
        self.context = context
    }
    package subscript(_ stage: FrameStage) -> Double {
        get { stages[stage.index] }
        set { stages[stage.index] = newValue.isFinite ? max(0, newValue) : 0 }
    }
}

package struct FrameHitch: Codable, Sendable {
    package let at: Double
    package let context: FrameContext
    package let presentationGap: Double?
    package let frame: RuntimeFrame?
    var cost: Double { max(presentationGap ?? 0, frame.map { $0.stages.max() } ?? 0, frame?.gpu ?? 0, frame?.requestInterval ?? 0) }
}

package struct FrameCadence: Codable, Sendable {
    package let requestedPeriodMilliseconds: Double?
    package let observedPeriodMilliseconds: Double?
    package let p95ToRequestedPeriodRatio: Double?
    package let intervalSamples: Int
    package let intervalsOver50Milliseconds: Int
    package let intervalsOver100Milliseconds: Int
    package let presentationTargetsCompared: Int
    package let presentationsAfterTarget: Int
}

package struct RuntimeProfile: Codable, Sendable {
    package let context: FrameContext
    package let samples: Int
    package let fps: Double?
    package let frameP95: Double?
    package let presentationSamples: Int
    package let presentationSeconds: Double
    package let cadence: FrameCadence?
    package let displayLeadP95: Double?
    package let presentationLatenessP95: Double?
    package let gpuP95: Double?
    package let cpuP95: Double?
    package let encodingCPUP95: Double?
    package let transparencySortCPUP95: Double?
    package let requestP95: Double?
    package let requestMax: Double?
    package let deadlineMisses: Int
    package let stages: [String: Double]
    package let visibleColumns: Int
    package let drawCalls: Int
    package let quads: Int
    package let cloudCells: Int
    package let weatherColumns: Int
    package let missingLightColumns: Int
    package let effectEmitters: Int
    package let camera: [Double]
    package let cameraForward: [Float]
    package let missedRequests: Int
    package let busyGPU: Int
    package let seconds: Double
}

package struct RuntimeMetrics: Sendable {
    package static let capacity = 1200
    package static let window = 5.0
    private var frames: [RuntimeFrame] = []
    private var presentations: [(time: Double, context: FrameContext, segment: Int)] = []
    private var nextFrameID: UInt64 = 0
    private var presentationIndex = 0
    private var segment = 0
    private var streams: [UUID?: (time: Double, context: FrameContext, segment: Int)] = [:]
    private var hitches: [FrameHitch] = []
    package private(set) var missedRequests = 0
    package private(set) var busyGPU = 0
    package var count: Int { frames.count }

    package func recordedFrames(since time: Double) -> [RuntimeFrame] {
        frames.filter { ($0.timing?.encodingStartedAt ?? $0.at) >= time }
    }

    package init() {
        frames.reserveCapacity(Self.capacity)
        presentations.reserveCapacity(Self.capacity)
    }

    package mutating func missed(_ count: Int = 1, gpu: Bool = false) {
        missedRequests += count
        if gpu { busyGPU += 1 }
    }

    @discardableResult package mutating func record(_ value: RuntimeFrame) -> UInt64? {
        var frame = value
        if let gpu = frame.gpu, !gpu.isFinite || gpu < 0 { frame.gpu = nil }
        if let interval = frame.requestInterval, !interval.isFinite || interval < 0 { frame.requestInterval = nil }
        if let lateness = frame.deadlineLateness, !lateness.isFinite || lateness < 0 { frame.deadlineLateness = nil }
        guard frame.at.isFinite, frame.at > 0 else { return nil }
        let id = nextFrameID
        nextFrameID &+= 1
        frame.id = id
        if frames.count < Self.capacity { frames.append(frame) } else { frames[Int(id % UInt64(Self.capacity))] = frame }
        updateHitch(frame)
        return id
    }

    package mutating func committed(frameID: UInt64, startedAt: Double, finishedAt: Double) {
        guard startedAt.isFinite, startedAt > 0, finishedAt.isFinite, finishedAt >= startedAt, let index = frameIndex(frameID) else { return }
        frames[index].timing?.commitStartedAt = startedAt
        frames[index].timing?.commitFinishedAt = finishedAt
        frames[index][.submit] += (finishedAt - startedAt) * 1000
        if let deadline = frames[index].timing?.submissionDeadline, deadline.isFinite {
            frames[index].deadlineLateness = max(0, (finishedAt - deadline) * 1000)
        }
        updateHitch(frames[index])
    }

    package mutating func completed(frameID: UInt64, gpuStartedAt: Double, gpuFinishedAt: Double, callbackAt: Double, recordedAt: Double) {
        guard let index = frameIndex(frameID) else { return }
        if gpuStartedAt.isFinite, gpuStartedAt > 0, gpuFinishedAt.isFinite, gpuFinishedAt >= gpuStartedAt {
            frames[index].gpu = (gpuFinishedAt - gpuStartedAt) * 1000
            frames[index].timing?.gpuStartedAt = gpuStartedAt
            frames[index].timing?.gpuFinishedAt = gpuFinishedAt
        }
        if callbackAt.isFinite, callbackAt > 0 {
            frames[index].at = callbackAt
            frames[index].timing?.completionCallbackAt = callbackAt
        }
        if recordedAt.isFinite, recordedAt > 0 { frames[index].timing?.completionRecordedAt = recordedAt }
        updateHitch(frames[index])
    }

    private func frameIndex(_ id: UInt64) -> Int? {
        let index = Int(id % UInt64(Self.capacity))
        return index < frames.count && frames[index].id == id ? index : nil
    }

    private mutating func updateHitch(_ frame: RuntimeFrame) {
        if let index = hitches.firstIndex(where: { $0.frame?.id == frame.id }) {
            let hitch = hitches[index]
            hitches[index] = FrameHitch(at: hitch.at, context: hitch.context, presentationGap: hitch.presentationGap, frame: frame)
            return
        }
        let cpu = frame.stages.sum() - frame[.queue]
        let workThreshold = max(16.67, frame.context.frameBudget)
        if cpu >= workThreshold || frame[.queue] >= workThreshold || (frame.gpu ?? 0) >= workThreshold
            || (frame.requestInterval ?? 0) >= frame.context.hitchThreshold
        {
            keep(FrameHitch(at: frame.at, context: frame.context, presentationGap: nil, frame: frame))
        }
    }

    package mutating func presented(at time: Double, context: FrameContext, presentationID: UUID? = nil, frameID: UInt64? = nil) {
        let index = frameID.flatMap(frameIndex).flatMap { frames[$0].context == context && frames[$0].presentationID == presentationID ? $0 : nil }
        if time.isFinite, time > 0, let index {
            frames[index].timing?.presentedAt = time
            updateHitch(frames[index])
        }
        let previous = streams[presentationID]
        guard time.isFinite, time > (previous?.time ?? 0) else { return }
        let currentSegment: Int
        if let previous, previous.context == context {
            currentSegment = previous.segment
            if (time - previous.time) * 1000 >= context.hitchThreshold {
                keep(FrameHitch(at: time, context: context, presentationGap: (time - previous.time) * 1000, frame: index.map { frames[$0] }))
            }
        } else {
            segment += 1
            currentSegment = segment
        }
        if streams[presentationID] == nil, streams.count >= 16, let oldest = streams.min(by: { $0.value.time < $1.value.time }) {
            streams.removeValue(forKey: oldest.key)
        }
        streams[presentationID] = (time, context, currentSegment)
        let sample = (time, context, currentSegment)
        if presentations.count < Self.capacity { presentations.append(sample) } else { presentations[presentationIndex] = sample }
        presentationIndex = (presentationIndex + 1) % Self.capacity
    }

    private mutating func keep(_ hitch: FrameHitch) {
        if let id = hitch.frame?.id, let index = hitches.firstIndex(where: { $0.frame?.id == id }) {
            let previous = hitches[index]
            hitches[index] = FrameHitch(
                at: hitch.presentationGap == nil ? previous.at : hitch.at, context: hitch.context,
                presentationGap: hitch.presentationGap ?? previous.presentationGap, frame: hitch.frame)
            return
        }
        if let index = hitches.lastIndex(where: { $0.context == hitch.context && floor($0.at) == floor(hitch.at) }) {
            if hitch.cost > hitches[index].cost { hitches[index] = hitch }
        } else {
            hitches.append(hitch)
            if hitches.count > 32 { hitches.removeFirst(hitches.count - 32) }
        }
    }

    package func recentHitches(at time: Double) -> [FrameHitch] { hitches.filter { $0.at >= time - 120 && $0.at <= time }.sorted { $0.at < $1.at } }

    package func profiles(at time: Double) -> [RuntimeProfile] {
        let recent = frames.filter { $0.at >= time - Self.window && $0.at <= time }
        var contexts: [FrameContext] = []
        for frame in recent.sorted(by: { $0.at > $1.at }) where !contexts.contains(frame.context) { contexts.append(frame.context) }
        return contexts.map { context in
            let samples = recent.filter { $0.context == context }
            let latest = samples.max(by: { $0.at < $1.at })!
            let shown = presentations.filter { $0.context == context && $0.time >= time - Self.window && $0.time <= time }
            let pairs = Dictionary(grouping: shown, by: \.segment).values.flatMap { segment in
                let times = segment.map(\.time).sorted()
                return zip(times, times.dropFirst()).map { (earlier: $0, later: $1) }
            }
            let intervals = pairs.map { ($0.later - $0.earlier) * 1000 }
            let intervalSummary = MetricSummary(intervals)
            let span = intervals.reduce(0, +) / 1000
            let frameP95 = intervalSummary.value(at: 0.95)
            let requestedPeriod = context.requestedPeriodMilliseconds
            let presentationLateness = samples.compactMap { frame -> Double? in
                guard let target = frame.timing?.targetPresentationAt, let shown = frame.timing?.presentedAt else { return nil }
                return max(0, (shown - target) * 1000)
            }
            let cadence = FrameCadence(
                requestedPeriodMilliseconds: requestedPeriod, observedPeriodMilliseconds: intervalSummary.value(at: 0.5),
                p95ToRequestedPeriodRatio: requestedPeriod.flatMap { period in frameP95.map { $0 / period } }, intervalSamples: intervals.count,
                intervalsOver50Milliseconds: pairs.count { $0.later > $0.earlier + 0.05 },
                intervalsOver100Milliseconds: pairs.count { $0.later > $0.earlier + 0.1 },
                presentationTargetsCompared: presentationLateness.count, presentationsAfterTarget: presentationLateness.count { $0 > 0 })
            let stages = Dictionary(uniqueKeysWithValues: FrameStage.allCases.map { stage in (stage.rawValue, Self.p95(samples.map { $0[stage] }) ?? 0) })
            return RuntimeProfile(
                context: context, samples: samples.count, fps: span > 0 ? Double(intervals.count) / span : nil,
                frameP95: frameP95, presentationSamples: shown.count, presentationSeconds: span, cadence: cadence,
                displayLeadP95: Self.p95(
                    samples.compactMap { frame in
                        guard let target = frame.timing?.targetPresentationAt, let callback = frame.timing?.callbackAt else { return nil }
                        return max(0, (target - callback) * 1000)
                    }),
                presentationLatenessP95: Self.p95(presentationLateness), gpuP95: Self.p95(samples.compactMap(\.gpu)),
                cpuP95: Self.p95(samples.map { frame in FrameStage.allCases.filter { $0 != .queue }.reduce(0) { $0 + frame[$1] } }),
                encodingCPUP95: Self.p95(samples.compactMap(\.encodingCPU)),
                transparencySortCPUP95: Self.p95(samples.compactMap(\.transparencySortCPU)),
                requestP95: Self.p95(samples.compactMap(\.requestInterval)), requestMax: samples.compactMap(\.requestInterval).max(),
                deadlineMisses: samples.filter { ($0.deadlineLateness ?? 0) > 0 }.count,
                stages: stages, visibleColumns: latest.visibleColumns, drawCalls: latest.drawCalls, quads: latest.quads, cloudCells: latest.cloudCells,
                weatherColumns: latest.weatherColumns, missingLightColumns: latest.missingLightColumns, effectEmitters: latest.effectEmitters,
                camera: [latest.camera.x, latest.camera.y, latest.camera.z],
                cameraForward: [latest.cameraForward.x, latest.cameraForward.y, latest.cameraForward.z], missedRequests: missedRequests, busyGPU: busyGPU,
                seconds: min(Self.window, max(0, time - (samples.map(\.at).min() ?? time))))
        }
    }

    private static func p95(_ values: [Double]) -> Double? {
        let ordered = values.filter { $0.isFinite && $0 >= 0 }.sorted()
        return ordered.isEmpty ? nil : ordered[Int(Double(ordered.count - 1) * 0.95)]
    }
}
