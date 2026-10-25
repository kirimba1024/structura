import Foundation

package enum FrameStage: String,CaseIterable,Codable,Sendable {
    case input,simulation,hover,gizmo,queue,prepare,cull,terrain,objects,preview,sky,clouds,weather,overlays,submit,effects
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

package struct FrameContext: Equatable,Codable,Sendable {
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
    package init(lighting: String,savedLight: Bool,weather: String,clouds: Bool,width: Int,height: Int,dayTime: Int? = nil,visibleWidth: Int? = nil,terrainPath: String? = nil,scene: String? = nil,isolationReady: Bool? = nil,presentation: String? = nil) {
        self.lighting = lighting; self.savedLight = savedLight; self.weather = weather; self.clouds = clouds; self.width = width; self.height = height
        self.dayTime = dayTime
        self.visibleWidth = visibleWidth
        self.terrainPath = terrainPath
        self.scene = scene; self.isolationReady = isolationReady
        self.presentation = presentation
    }
}

package struct RuntimeFrame: Codable,Sendable {
    package var at: Double
    package let context: FrameContext
    package var presentationID: UUID?
    package var stages = SIMD16<Double>(repeating: 0)
    package var gpu: Double?
    package var encodingCPU: Double?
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
    package init(at: Double,context: FrameContext) { self.at = at; self.context = context }
    package subscript(_ stage: FrameStage) -> Double {
        get { stages[stage.index] }
        set { stages[stage.index] = newValue.isFinite ? max(0,newValue) : 0 }
    }
}

package struct FrameHitch: Codable,Sendable {
    package let at: Double
    package let context: FrameContext
    package let presentationGap: Double?
    package let frame: RuntimeFrame?
    fileprivate var cost: Double { max(presentationGap ?? 0,frame.map { $0.stages.max() } ?? 0,frame?.gpu ?? 0,frame?.requestInterval ?? 0) }
}

package struct RuntimeProfile: Codable,Sendable {
    package let context: FrameContext
    package let samples: Int
    package let fps: Double?
    package let frameP95: Double?
    package let gpuP95: Double?
    package let cpuP95: Double?
    package let encodingCPUP95: Double?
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
    private var presentations: [(time: Double,context: FrameContext,segment: Int)] = []
    private var frameIndex = 0
    private var presentationIndex = 0
    private var segment = 0
    private var lastContext: FrameContext?
    private var lastPresentationID: UUID?
    private var lastPresentation = 0.0
    private var hitches: [FrameHitch] = []
    package private(set) var missedRequests = 0
    package private(set) var busyGPU = 0
    package var count: Int { frames.count }

    package init() { frames.reserveCapacity(Self.capacity); presentations.reserveCapacity(Self.capacity) }

    package mutating func missed(gpu: Bool = false) {
        missedRequests += 1
        if gpu { busyGPU += 1 }
    }

    package mutating func record(_ value: RuntimeFrame) {
        var frame = value
        if let gpu = frame.gpu,!gpu.isFinite || gpu < 0 { frame.gpu = nil }
        if let interval = frame.requestInterval,!interval.isFinite || interval < 0 { frame.requestInterval = nil }
        if let lateness = frame.deadlineLateness,!lateness.isFinite || lateness < 0 { frame.deadlineLateness = nil }
        guard frame.at.isFinite,frame.at > 0 else { return }
        if frames.count < Self.capacity { frames.append(frame) }
        else { frames[frameIndex] = frame }
        frameIndex = (frameIndex+1)%Self.capacity
        let cpu = frame.stages.sum()-frame[.queue]
        if cpu >= 16.67 || frame[.queue] >= 16.67 || (frame.gpu ?? 0) >= 16.67 || (frame.requestInterval ?? 0) >= 25 {
            keep(FrameHitch(at: frame.at,context: frame.context,presentationGap: nil,frame: frame))
        }
    }

    package mutating func presented(at time: Double,context: FrameContext,presentationID: UUID? = nil) {
        guard time.isFinite,time > lastPresentation else { return }
        let continuous = lastContext == context && lastPresentationID == presentationID
        if continuous,lastPresentation > 0,time-lastPresentation >= 0.025 {
            let latest = frames.filter { $0.context == context && $0.presentationID == presentationID && $0.at <= time && $0.at >= time-0.5 }.max { $0.at < $1.at }
            keep(FrameHitch(at: time,context: context,presentationGap: (time-lastPresentation)*1000,frame: latest))
        }
        lastPresentation = time
        if !continuous { segment += 1 }
        lastContext = context; lastPresentationID = presentationID
        let sample = (time,context,segment)
        if presentations.count < Self.capacity { presentations.append(sample) }
        else { presentations[presentationIndex] = sample }
        presentationIndex = (presentationIndex+1)%Self.capacity
    }

    private mutating func keep(_ hitch: FrameHitch) {
        if let index = hitches.lastIndex(where: { $0.context == hitch.context && floor($0.at) == floor(hitch.at) }) {
            if hitch.cost > hitches[index].cost { hitches[index] = hitch }
        } else {
            hitches.append(hitch)
            if hitches.count > 32 { hitches.removeFirst(hitches.count-32) }
        }
    }

    package func recentHitches(at time: Double) -> [FrameHitch] { hitches.filter { $0.at >= time-120 && $0.at <= time }.sorted { $0.at < $1.at } }

    package func profiles(at time: Double) -> [RuntimeProfile] {
        let recent = frames.filter { $0.at >= time-Self.window && $0.at <= time }
        var contexts: [FrameContext] = []
        for frame in recent.sorted(by: { $0.at > $1.at }) where !contexts.contains(frame.context) { contexts.append(frame.context) }
        return contexts.map { context in
            let samples = recent.filter { $0.context == context }
            let latest = samples.max(by: { $0.at < $1.at })!
            let shown = presentations.filter { $0.context == context && $0.time >= time-Self.window && $0.time <= time }
            let lastSegment = shown.map(\.segment).max()
            let times = shown.filter { $0.segment == lastSegment }.map(\.time).sorted()
            let span = (times.last ?? 0)-(times.first ?? 0)
            let intervals = zip(times.dropFirst(),times).map { ($0-$1)*1000 }
            let stages = Dictionary(uniqueKeysWithValues: FrameStage.allCases.map { stage in (stage.rawValue,Self.p95(samples.map { $0[stage] }) ?? 0) })
            return RuntimeProfile(context: context,samples: samples.count,fps: times.count > 1 && span > 0 ? Double(times.count-1)/span : nil,
                frameP95: Self.p95(intervals),gpuP95: Self.p95(samples.compactMap(\.gpu)),
                cpuP95: Self.p95(samples.map { frame in FrameStage.allCases.filter { $0 != .queue }.reduce(0) { $0+frame[$1] } }),
                encodingCPUP95: Self.p95(samples.compactMap(\.encodingCPU)),
                requestP95: Self.p95(samples.compactMap(\.requestInterval)),requestMax: samples.compactMap(\.requestInterval).max(),
                deadlineMisses: samples.filter { ($0.deadlineLateness ?? 0) > 0 }.count,
                stages: stages,visibleColumns: latest.visibleColumns,drawCalls: latest.drawCalls,quads: latest.quads,cloudCells: latest.cloudCells,
                weatherColumns: latest.weatherColumns,missingLightColumns: latest.missingLightColumns,effectEmitters: latest.effectEmitters,camera: [latest.camera.x,latest.camera.y,latest.camera.z],
                cameraForward: [latest.cameraForward.x,latest.cameraForward.y,latest.cameraForward.z],missedRequests: missedRequests,busyGPU: busyGPU,
                seconds: min(Self.window,max(0,time-(samples.map(\.at).min() ?? time))))
        }
    }

    private static func p95(_ values: [Double]) -> Double? {
        let ordered = values.filter { $0.isFinite && $0 >= 0 }.sorted()
        return ordered.isEmpty ? nil : ordered[Int(Double(ordered.count-1)*0.95)]
    }
}
