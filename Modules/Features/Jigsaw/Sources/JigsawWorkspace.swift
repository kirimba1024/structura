import Concurrency
import Foundation
import JigsawCore
import Observation
import Synchronization
import WorldModel

package enum JigsawSection: String, CaseIterable, Sendable {
    case parts = "Parts"
    case pools = "Pools"
    case processors = "Processors"
    case generation = "Generation"
    case checks = "Checks"
    case test = "Test"
}

package struct JigsawOperation: Sendable {
    fileprivate let task: Task<Void, Error>
    package var value: Void { get async throws { try await task.value } }
}

@Observable @MainActor package final class JigsawWorkspace {
    package private(set) var project: JigsawProject?
    package private(set) var file: URL?
    package private(set) var findings: [JigsawFinding] = []
    package private(set) var busy = false
    package private(set) var writing = false
    package private(set) var message = ""
    package private(set) var error = "" {
        didSet { if !error.isEmpty, error != oldValue { onError(error) } }
    }
    package private(set) var revision: UInt64 = 0
    package private(set) var identifier = UUID()
    package var selectedPart: String?
    package var selectedPool: String?
    package var selectedElement: UUID?
    package var graphSelection: String?
    package var graphNeighboursOnly = false
    package var graphExpanded = false
    package var creatingProject = false
    package var browsingMinecraftExamples = false
    package private(set) var minecraftExamples: [JigsawMinecraftExample] = []
    package private(set) var minecraftExamplesLoading = false
    package private(set) var minecraftExamplesError = ""
    package private(set) var minecraftExampleFailures: [String: String] = [:]
    @ObservationIgnored private let minecraftCatalogWork = LatestTask()
    package var showsStart: Bool { browsingMinecraftExamples || creatingProject || project.map { $0.parts.isEmpty && $0.pools.isEmpty } ?? true }
    package var newProjectName = "My structures"
    package var newPartName = "First room"
    package var graphCamera = JigsawGraphCamera()
    package var graphOffsets: [String: SIMD3<Double>] = [:]
    package private(set) var graph: JigsawGraph?
    package private(set) var graphRevision: UInt64?
    @ObservationIgnored private let graphWork = LatestTask()
    package var shown = false
    package var section = JigsawSection.parts
    package var runtimeJava: URL?
    package var runtimeServer: URL?
    package var runtimeEula: URL?
    package var runtimeWorld: URL?
    package var runtimeMode = JigsawRuntimeConfiguration.Mode.assembly
    package var runtimeSeed = "1"
    package var runtimeX = 0
    package var runtimeY = 80
    package var runtimeZ = 0
    package private(set) var lastTest: JigsawRuntimeResult?
    package var connectorInput: JigsawConnector? {
        didSet { if connectorInput != oldValue { connectionMatches = [] } }
    }
    package private(set) var cachedPart: String?
    package private(set) var cachedPartRevision: UInt64?
    package private(set) var connectorOriginal: JigsawConnector?
    package private(set) var connectorRevision: UInt64?
    package private(set) var connectorPart: String?
    package private(set) var connectionMatches: [JigsawConnection] = []
    package private(set) var processorInputID: String?
    package var processorInputText = ""
    package private(set) var processorOriginalText = ""
    package var hasPendingInput: Bool { connectorInput != connectorOriginal || processorInputText != processorOriginalText }
    package var isDirty: Bool { project != saved }
    package var canUndo: Bool { !busy && !undoStack.isEmpty }
    package var canRedo: Bool { !busy && !redoStack.isEmpty }
    @ObservationIgnored private var saved: JigsawProject?
    @ObservationIgnored private var digest: Data?
    @ObservationIgnored private var undoStack: [JigsawProject] = []
    @ObservationIgnored private var redoStack: [JigsawProject] = []
    @ObservationIgnored private var task: Task<Void, Error>?
    @ObservationIgnored private var coalescingKey: String?
    @ObservationIgnored private var runtimeCancellation: JigsawCancellation?
    @ObservationIgnored private let worker = WorkPool(name: "Jigsaw project", count: 1, priority: .maintenance, scheduler: WorkScheduler())
    @ObservationIgnored private let onError: @MainActor (String) -> Void

    package init(onError: @escaping @MainActor (String) -> Void = { _ in }) { self.onError = onError }

    package func create(id: String) throws {
        guard !busy, !hasPendingInput else { throw WorldError.invalid("Finish the current jigsaw operation or pending fields first") }
        install(JigsawProject(id: try JigsawID.canonical(id)), findings: [], label: "New jigsaw project")
    }

    package func create(name: String) throws {
        guard !busy, !hasPendingInput else { throw WorldError.invalid("Finish the current jigsaw operation or pending fields first") }
        install(try JigsawNames.project(name), findings: [], label: "New jigsaw project")
    }

    package func update(_ value: JigsawProject, label: String, coalescing key: String? = nil) {
        guard !busy, let old = project, old != value else { return }
        guard value.pools.count <= 256, value.pools.reduce(0, { $0 + $1.elements.count }) <= 4096, value.processors.count <= 256 else {
            error = "The project supports at most 256 pools, 4096 weighted elements and 256 processor lists"
            return
        }
        if key == nil || coalescingKey != key { undoStack.append(metadata(old)) }
        coalescingKey = key
        redoStack = []
        trimHistory()
        project = value
        findings = []
        connectionMatches = []
        revision &+= 1
        error = ""
        message = label
    }

    package func undo() {
        guard !busy, let value = undoStack.popLast(), let current = project else { return }
        redoStack.append(metadata(current))
        var restored = value
        restored.parts = current.parts
        project = restored
        findings = []
        connectionMatches = []
        revision &+= 1
        message = "Undo project change"
        coalescingKey = nil
    }

    package func redo() {
        guard !busy, let value = redoStack.popLast(), let current = project else { return }
        undoStack.append(metadata(current))
        var restored = value
        restored.parts = current.parts
        project = restored
        findings = []
        connectionMatches = []
        revision &+= 1
        message = "Redo project change"
        coalescingKey = nil
    }

    package func readConnector(_ value: JigsawConnector, revision: UInt64, part: String) throws {
        guard !hasPendingInput else { throw WorldError.invalid("Apply or discard the current connector fields first") }
        connectorInput = value
        connectorOriginal = value
        connectorRevision = revision
        connectorPart = part
        section = .parts
        connectionMatches = []
    }

    package func checkConnections() {
        guard let project, let connector = connectorInput else { return }
        run("Checking connector matches") { check in
            try project.connections(for: connector, check: check)
        } receive: { matches in
            guard self.connectorInput == connector else { return }
            self.connectionMatches = matches
            self.message = "\(matches.count) matching connectors · static names and orientations only"
        }
    }

    package func discardInput() {
        discardConnectorInput()
        discardProcessorInput()
    }

    package func discardConnectorInput() {
        connectorInput = nil
        connectorOriginal = nil
        connectorRevision = nil
        connectorPart = nil
        connectionMatches = []
    }

    package func discardProcessorInput() {
        processorInputID = nil
        processorInputText = ""
        processorOriginalText = ""
    }

    package func editProcessor(_ id: String, creating: Bool = false) {
        guard !busy, !hasPendingInput, var project else {
            error = "Apply or discard pending fields first"
            return
        }
        do {
            let id = try JigsawID.canonical(id)
            if creating {
                guard project.processors[id] == nil, project.processors.count < 256 else {
                    throw WorldError.invalid("Choose a new processor ID; the project supports at most 256 lists")
                }
                project.processors[id] = .object(["processors": .array([])])
                commit(project, label: "Added processors " + id)
            }
            guard let value = project.processors[id] else { throw WorldError.invalid("Choose processors from this project") }
            run("Opening processor fields") { _ in
                String(decoding: try value.data(), as: UTF8.self)
            } receive: { text in
                self.processorInputID = id
                self.processorInputText = text
                self.processorOriginalText = text
                self.section = .processors
            }
        } catch { report(error) }
    }

    package func applyProcessor() {
        guard let id = processorInputID, let project else { return }
        let text = processorInputText
        run("Checking processor fields") { _ in
            let bytes = Data(text.utf8)
            guard bytes.count <= 1 << 20 else { throw WorldError.invalid("Processor fields exceed 1 MiB") }
            let value = try JSONDecoder().decode(JigsawJSON.self, from: bytes)
            guard value.fields?["processors"]?.items != nil else { throw WorldError.invalid("Processor fields require an object with a processors array") }
            var result = project
            result.processors[id] = value
            guard try result.processors.values.reduce(0, { try $0 + $1.data().count }) <= 16 << 20 else {
                throw WorldError.invalid("Processor lists exceed the 16 MiB metadata budget")
            }
            return result
        } receive: { value in
            guard self.processorInputID == id, self.processorInputText == text else { return }
            self.commit(value, label: "Applied processors " + id)
            self.processorOriginalText = text
        }
    }

    package func acceptedConnector(_ value: JigsawConnector) {
        if connectorInput == value { discardConnectorInput() }
    }

    package func markPartRevision(_ revision: UInt64, part: String) {
        cachedPart = part
        cachedPartRevision = revision
    }

    @discardableResult package func createExample(id: String, name: String? = nil) -> JigsawOperation {
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields first"))
        }
        return run("Creating example pack") { check in
            var value = try JigsawExample.project(id: id, check: check)
            if let name { value.displayName = try JigsawNames.checked(name) }
            return (value, value.findings())
        } receive: { value in
            self.install(value.0, findings: value.1, label: "Created five-room example")
        }
    }

    @discardableResult package func open(_ file: URL) -> JigsawOperation {
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields first"))
        }
        return run("Opening jigsaw project") { check in
            let value = try JigsawProjectFiles.read(file, check: check)
            return (value.0, value.1, value.0.findings())
        } receive: { value in
            self.install(value.0, file: file, digest: value.1, persisted: true, findings: value.2, label: "Opened " + file.lastPathComponent)
        }
    }

    @discardableResult package func importPack(_ structure: URL) -> JigsawOperation {
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields first"))
        }
        return run("Importing jigsaw datapack") { check in
            let value = try JigsawPackImport.structure(structure, check: check)
            return (value, value.findings())
        } receive: { value in
            self.install(value.0, findings: value.1, label: "Imported " + value.0.id)
        }
    }

    package func loadMinecraftExamples(_ client: URL?) {
        minecraftCatalogWork.cancel()
        if !minecraftExampleFailures.isEmpty { error = "" }
        minecraftExamples = []
        minecraftExamplesError = ""
        minecraftExampleFailures = [:]
        minecraftExamplesLoading = false
        guard let client else {
            minecraftExamplesError = "Choose the Minecraft Java 1.21.1 client in Resources to browse its examples."
            return
        }
        minecraftExamplesLoading = true
        minecraftCatalogWork.start { [weak self] ticket in
            guard let self else { return }
            defer { if minecraftCatalogWork.accepts(ticket) { minecraftExamplesLoading = false } }
            do {
                let values = try await worker.runCancellable { check in try JigsawMinecraftExamples.catalog(client, check: check) }
                guard minecraftCatalogWork.accepts(ticket), browsingMinecraftExamples else { return }
                minecraftExamples = values
            } catch is CancellationError {} catch {
                guard minecraftCatalogWork.accepts(ticket), browsingMinecraftExamples else { return }
                minecraftExamplesError = error.localizedDescription
            }
        }
    }

    package func stopBrowsingMinecraftExamples() {
        minecraftCatalogWork.cancel()
        minecraftExamplesLoading = false
        browsingMinecraftExamples = false
    }

    package func waitForMinecraftExamples() async { await minecraftCatalogWork.wait() }

    @discardableResult package func importMinecraftExample(_ id: String, client: URL, name: String, accept: @escaping @MainActor () -> Bool = { true }) -> JigsawOperation {
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields first"))
        }
        do { _ = try JigsawNames.checked(name) } catch { return rejected(error) }
        return run("Preparing Minecraft copy") { check in
            let value = try JigsawMinecraftExamples.project(id, client: client, name: name, check: check)
            return (value, value.findings())
        } receive: { value in
            guard accept() else { throw CancellationError() }
            self.install(value.0, findings: value.1, label: "Created " + value.0.title + " · natural generation is off")
            if let first = value.0.extras["minecraft_start_part"]?.text { self.selectedPart = first; self.graphSelection = "part:" + first }
        } failure: { error in
            if self.minecraftExamples.contains(where: { $0.id == id }) { self.minecraftExampleFailures[id] = error.localizedDescription }
        }
    }

    private func install(_ value: JigsawProject, file: URL? = nil, digest: Data? = nil, persisted: Bool = false, findings: [JigsawFinding], label: String) {
        stopBrowsingMinecraftExamples()
        graphWork.cancel()
        graph = nil
        graphRevision = nil
        graphSelection = nil
        graphOffsets = [:]
        graphCamera = JigsawGraphCamera()
        selectedPool = value.pools.first?.id
        selectedElement = nil
        project = value
        creatingProject = false
        newProjectName = value.title
        newPartName = value.parts.isEmpty ? "First room" : "Room \(value.parts.count+1)"
        saved = persisted ? value : nil
        self.file = file
        self.digest = digest
        selectedPart = value.parts.first?.id
        undoStack = []
        redoStack = []
        self.findings = findings
        revision &+= 1
        identifier = UUID()
        lastTest = nil
        coalescingKey = nil
        section = .parts
        cachedPart = nil
        cachedPartRevision = nil
        discardInput()
        error = ""
        message = label
    }

    package func addPart(id: String, clipboard: BlockClipboard, template: Data? = nil) {
        guard let snapshot = project else { return }
        run("Preparing jigsaw part") { check in
            let part = try template.map { try JigsawPart(id: id, template: $0, check: check) } ?? JigsawPart(id: id, clipboard: clipboard, check: check)
            var result = snapshot
            try result.put(part)
            return result
        } receive: { value in
            self.commit(value, label: "Captured " + id, history: false)
            self.selectedPart = (try? JigsawID.canonical(id)) ?? id
        }
    }

    package func checkProject() {
        guard let snapshot = project else { return }
        run("Checking jigsaw project") { _ in
            snapshot.findings()
        } receive: { findings in
            self.findings = findings
            self.message = "\(findings.filter { $0.severity == "error" }.count) errors · \(findings.filter { $0.severity == "warning" }.count) warnings"
        }
    }

    package func installPart(_ part: JigsawPart, name: String? = nil) throws {
        guard !busy, var value = project else { throw WorldError.invalid("Open an idle jigsaw project first") }
        try value.put(part)
        if let name {
            var names = value.names ?? [:]
            names[part.id] = try JigsawNames.checked(name)
            value.names = names
        }
        if value != project { commit(value, label: "Updated " + part.id, history: false) }
        selectedPart = part.id
        if name != nil { newPartName = "Room \(value.parts.count+1)" }
    }

    package func refreshGraph() {
        guard let project, graphRevision != revision else { return }
        let generation = identifier, revision = revision
        graphWork.start { [weak self] ticket in
            guard let self else { return }
            do {
                let value = try await worker.runCancellable { check in try JigsawGraph(project, check: check) }
                guard graphWork.accepts(ticket), identifier == generation, self.revision == revision else { return }
                graph = value
                graphRevision = revision
                graphOffsets = graphOffsets.filter { key, _ in value.nodes.contains { $0.id == key } }
                if let selected = graphSelection, !value.nodes.contains(where: { $0.id == selected }), !value.edges.contains(where: { $0.id == selected }) { graphSelection = nil }
            } catch is CancellationError {} catch {
                guard graphWork.accepts(ticket), identifier == generation, self.revision == revision else { return }
                report(error)
            }
        }
    }

    package func waitForGraph() async { await graphWork.wait() }

    package func fitGraph() {
        graphCamera = JigsawGraphCamera()
        guard let graph, !graph.nodes.isEmpty else { return }
        let selectedEdge = graph.edges.first { $0.id == graphSelection }
        let focus = selectedEdge.map { Set([$0.from, $0.to]) } ?? Set([graphSelection].compactMap { $0 })
        let neighbours = Set(graph.edges.filter { focus.contains($0.from) || focus.contains($0.to) }.flatMap { [$0.from, $0.to] }).union(focus)
        let nodes = graphNeighboursOnly && !neighbours.isEmpty ? graph.nodes.filter { neighbours.contains($0.id) } : graph.nodes
        let points = nodes.map { $0.center + (graphOffsets[$0.id] ?? .zero) }
        let low = points.reduce(SIMD3<Double>(repeating: .infinity)) { SIMD3(min($0.x, $1.x), min($0.y, $1.y), min($0.z, $1.z)) }
        let high = points.reduce(SIMD3<Double>(repeating: -.infinity)) { SIMD3(max($0.x, $1.x), max($0.y, $1.y), max($0.z, $1.z)) }
        graphCamera.center = (low + high) / 2
        let d = high - low
        graphCamera.radius = max(16, sqrt(d.x * d.x + d.y * d.y + d.z * d.z) / 2 + 8)
    }

    @discardableResult package func save(to destination: URL? = nil) -> JigsawOperation {
        guard let snapshot = project else { return rejected(WorldError.invalid("Create or open a jigsaw project first")) }
        guard let destination = destination ?? file else { return rejected(WorldError.invalid("Choose where to save the jigsaw project first")) }
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields before saving"))
        }
        let expected = destination == file ? digest : nil
        return run("Saving jigsaw project", writing: true) { check in
            try JigsawProjectFiles.save(snapshot, to: destination, expected: expected, check: check)
        } receive: { fingerprint in
            self.saved = snapshot
            self.file = destination
            self.digest = fingerprint
            self.message = "Saved " + destination.lastPathComponent
        }
    }

    @discardableResult package func export(to destination: URL, modResources: Bool = false) -> JigsawOperation {
        guard let snapshot = project else { return rejected(WorldError.invalid("Create or open a jigsaw project first")) }
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields before exporting"))
        }
        return run("Exporting jigsaw pack", writing: true) { check in
            try JigsawProjectFiles.export(snapshot, to: destination, modResources: modResources, check: check)
        } receive: { paths in
            self.message = "Exported \(paths.count) files to " + destination.path
        }
    }

    @discardableResult package func test(_ configuration: JigsawRuntimeConfiguration) -> JigsawOperation {
        guard !busy else { return rejected(WorldError.invalid("Finish the current jigsaw operation first")) }
        guard let snapshot = project else { return rejected(WorldError.invalid("Create or open a jigsaw project first")) }
        guard !hasPendingInput else {
            return rejected(WorldError.invalid("Apply or discard pending jigsaw fields before testing"))
        }
        let projectID = identifier
        let cancellation = JigsawCancellation()
        runtimeCancellation = cancellation
        lastTest = nil
        let update: @Sendable (String) -> Void = { [weak self] message in
            guard let self else { return }
            Task { @MainActor in
                guard self.identifier == projectID, self.busy else { return }
                self.message = message
            }
        }
        return run("Testing in Minecraft") { check in
            try withoutActuallyEscaping(check) { borrowed in
                try JigsawRuntime.run(
                    snapshot, configuration: configuration,
                    check: {
                        try borrowed()
                        try cancellation.check()
                    }, progress: update)
            }
        } receive: { result in
            self.lastTest = result
            self.message = "Minecraft \(result.mode.rawValue) saved · \(result.chunks) chunks · \(String(format: "%.1f", result.elapsed)) s"
        }
    }

    package func cancel() {
        if minecraftCatalogWork.running {
            minecraftCatalogWork.cancel()
            minecraftExamplesLoading = false
            minecraftExamplesError = "Loading examples cancelled. Choose Minecraft examples again to retry."
            return
        }
        guard !writing else {
            message = "Finishing the accepted write…"
            return
        }
        if let runtimeCancellation {
            runtimeCancellation.cancel()
            message = "Stopping Minecraft…"
            return
        }
        task?.cancel()
    }

    package func waitUntilIdle() async { _ = try? await task?.value }

    package func report(_ error: Error) { self.error = error.localizedDescription }

    private func rejected(_ error: Error) -> JigsawOperation {
        report(error)
        return JigsawOperation(task: Task { throw error })
    }

    @discardableResult private func run<T: Sendable>(
        _ label: String, writing: Bool = false, work: @escaping @Sendable (@Sendable () throws -> Void) throws -> T, receive: @escaping @MainActor (T) throws -> Void,
        failure: @escaping @MainActor (Error) -> Void = { _ in }
    ) -> JigsawOperation {
        guard !busy else { return rejected(WorldError.invalid("Finish the current jigsaw operation first")) }
        busy = true
        self.writing = writing
        error = ""
        message = label + "…"
        let generation = revision
        let operation = Task<Void, Error> { [self] in
            defer {
                busy = false
                self.writing = false
                runtimeCancellation = nil
                task = nil
            }
            do {
                let result = try await worker.runCancellable(work)
                guard generation == revision else { throw CancellationError() }
                if !writing { try Task.checkCancellation() }
                try receive(result)
            } catch is CancellationError {
                message = label + " cancelled"
                throw CancellationError()
            } catch {
                failure(error)
                self.error = error.localizedDescription
                message = label + " failed"
                throw error
            }
        }
        task = operation
        return JigsawOperation(task: operation)
    }

    private func commit(_ value: JigsawProject, label: String, history: Bool = true) {
        if history, let old = project {
            undoStack.append(metadata(old))
            redoStack = []
        }
        trimHistory()
        project = value
        coalescingKey = nil
        findings = []
        connectionMatches = []
        revision &+= 1
        message = label
    }

    private func trimHistory() {
        while undoStack.count > 20 { undoStack.removeFirst() }
    }

    private func metadata(_ value: JigsawProject) -> JigsawProject {
        var result = value
        result.parts = []
        return result
    }
}

private final class JigsawCancellation: Sendable {
    private let cancelled = Mutex(false)
    func cancel() { cancelled.withLock { $0 = true } }
    func check() throws { if cancelled.withLock({ $0 }) { throw CancellationError() } }
}
