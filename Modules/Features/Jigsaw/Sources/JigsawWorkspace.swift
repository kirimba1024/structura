import Concurrency
import CryptoKit
import Foundation
import JigsawCore
import Observation
import Synchronization
import WorldFiles
import WorldModel

package enum JigsawView: String, CaseIterable, Sendable {
    case orbit = "3D"
    case top = "Top"
    case isometric = "Isometric"
}

package struct JigsawOperation: Sendable {
    fileprivate let task: Task<Void, Error>
    package var value: Void { get async throws { try await task.value } }
}

@Observable @MainActor package final class JigsawWorkspace {
    package typealias Generator =
        @Sendable (
            JigsawProject, JigsawRuntimeConfiguration, @Sendable () throws -> Void, @Sendable (String) -> Void
        ) throws -> (JigsawAssembly, String)

    package var present: (@MainActor (JigsawProject, JigsawScene, UUID, UInt64, String, @escaping @MainActor () -> Void) async throws -> Void)?
    package private(set) var project: JigsawProject?
    package private(set) var file: URL?
    package private(set) var sourceSHA256 = ""
    package private(set) var generationDetails = ""
    package private(set) var findings: [JigsawFinding] = []
    package private(set) var busy = false
    package private(set) var startedAt: Date?
    package private(set) var message = ""
    package private(set) var error = "" {
        didSet { if !error.isEmpty, error != oldValue { onError(error) } }
    }
    package private(set) var revision: UInt64 = 0
    package private(set) var identifier = UUID()
    package var selectedInstance: String?
    package var hoveredInstance: String?
    package var selectedConnection: String?
    package var hoveredConnection: String?
    package var connectionsShown = true
    package var view = JigsawView.orbit
    package var shown = false
    package private(set) var importChoices: [String] = []
    package var browsingMinecraftExamples = false
    package private(set) var minecraftExamples: [JigsawMinecraftExample] = []
    package private(set) var minecraftExamplesLoading = false
    package private(set) var minecraftExamplesError = ""
    package private(set) var minecraftExampleFailures: [String: String] = [:]
    package var runtimeJava: URL?
    package var runtimeServer: URL?
    package var runtimeEula: URL?
    package var runtimeSeed = "1"
    package var generationUnavailable: String? {
        if busy { return "Wait for the current Jigsaw operation to finish" }
        guard let project, !project.parts.isEmpty, !project.pools.isEmpty else { return "Open a pack with a generation recipe first" }
        if let invalid = findings.first(where: { $0.severity == "error" }) { return invalid.message }
        if runtimeJava == nil || runtimeServer == nil || runtimeEula == nil {
            return "Set up the local Minecraft generator to roll another layout."
        }
        return nil
    }
    package var variationDetails: String {
        guard let project else { return "" }
        return Self.resultDetails(project, sourceSHA256: sourceSHA256, generationDetails: generationDetails)
    }

    private static func resultDetails(_ project: JigsawProject, sourceSHA256: String, generationDetails: String = "") -> String {
        let seed = project.assembly?.seed.map(String.init) ?? "Unknown (prepared layout)"
        let layout = project.assembly?.customized == true ? "Layout: Prepared layout\nOriginal generation seed: \(seed)" : "Seed: \(seed)"
        return "Structure: \(project.id)\nSource SHA-256: \(sourceSHA256)\n\(layout)\n"
            + (generationDetails.isEmpty ? "Runtime: \(project.assembly?.runtime ?? "Unknown (prepared layout)")" : generationDetails)
    }
    @ObservationIgnored private var input: JigsawProject?
    @ObservationIgnored private var pendingPack: (resources: [String: Data], file: URL, sha256: Data)?
    @ObservationIgnored private let minecraftCatalogWork = LatestTask()
    @ObservationIgnored private var preparedScene: (revision: UInt64, value: JigsawScene)?
    @ObservationIgnored private var task: Task<Void, Error>?
    @ObservationIgnored private var runtimeCancellation: JigsawCancellation?
    @ObservationIgnored private let worker = WorkPool(name: "Jigsaw viewer", count: 1, priority: .maintenance, scheduler: WorkScheduler())
    @ObservationIgnored private let onError: @MainActor (String) -> Void
    @ObservationIgnored private let generator: Generator

    package init(onError: @escaping @MainActor (String) -> Void = { _ in }, generator: Generator? = nil) {
        self.onError = onError
        self.generator = generator ?? Self.generate
    }

    @discardableResult package func openExample() -> JigsawOperation {
        run("Opening example") { check in
            try Self.prepare(JigsawExample.preparedProject(id: "structura:example", check: check), check: check)
        } receive: { value in
            try await self.install(value, label: "Five-room example ready")
        }
    }

    @discardableResult package func open(_ file: URL) -> JigsawOperation {
        run("Opening Jigsaw") { check -> JigsawOpenedFile in
            let directory = try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            if file.pathExtension.lowercased() == "zip" || directory {
                let pack = try JigsawPackImport.contents(file, check: check)
                guard pack.structures.count == 1 else { return .choices(pack.resources, pack.structures, pack.sha256) }
                return .project(
                    try Self.prepare(
                        JigsawPackImport.pack(resources: pack.resources, structure: pack.structures[0], check: check), digest: pack.sha256, check: check))
            }
            guard file.pathExtension.lowercased() != "nbt" else {
                throw WorldError.invalid("This NBT file is one building template. Open a complete datapack ZIP or prepared Jigsaw project.")
            }
            let value = try JigsawProjectFiles.read(file, check: check)
            return .project(try Self.prepare(value.0, digest: value.1, check: check))
        } receive: { value in
            switch value {
            case .project(let prepared): try await self.install(prepared, file: file, label: "Opened " + file.lastPathComponent)
            case .choices(let resources, let choices, let digest):
                self.pendingPack = (resources, file, digest)
                self.importChoices = choices
                self.message = "Choose a structure to view"
            }
        }
    }

    @discardableResult package func chooseImportedStructure(_ id: String) -> JigsawOperation {
        guard let pack = pendingPack, importChoices.contains(id) else {
            return rejected(WorldError.invalid("Choose a structure from the opened pack"))
        }
        return run("Opening structure") { check in
            try Self.prepare(JigsawPackImport.pack(resources: pack.resources, structure: id, check: check), digest: pack.sha256, check: check)
        } receive: { value in
            try await self.install(value, file: pack.file, label: "Opened " + value.project.title)
        }
    }

    package func cancelImportChoice() {
        guard !busy else { return }
        importChoices = []
        pendingPack = nil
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

    @discardableResult package func importMinecraftExample(_ id: String, client: URL, accept: @escaping @MainActor () -> Bool = { true })
        -> JigsawOperation
    {
        run("Opening Minecraft example") { check in
            try Self.prepare(JigsawMinecraftExamples.project(id, client: client, name: JigsawNames.label(id), check: check), check: check)
        } receive: { value in
            guard accept() else { throw CancellationError() }
            try await self.install(value, label: "Opened " + value.project.title)
        } failure: { error in
            if self.minecraftExamples.contains(where: { $0.id == id }) { self.minecraftExampleFailures[id] = error.localizedDescription }
        }
    }

    package func sceneSource(_ scene: JigsawScene, file: URL) async throws -> StructureSource {
        try await worker.runCancellable { check in
            try check()
            return try StructureSource(value: scene.blocks, file: file)
        }
    }

    package func prepareScene() async throws -> JigsawScene {
        guard let snapshot = project else { throw WorldError.invalid("Open a Jigsaw file first") }
        if !busy, let cached = preparedScene, cached.revision == revision {
            preparedScene = nil
            return cached.value
        }
        var prepared: JigsawScene?
        let operation = run("Preparing 3D assembly") { check in
            try JigsawScene.prepare(snapshot, check: check)
        } receive: { value in
            prepared = value
        }
        try await operation.value
        guard let prepared else { throw CancellationError() }
        return prepared
    }

    @discardableResult package func generateAssembly(seed: Int64? = nil) -> JigsawOperation {
        if let reason = generationUnavailable { return rejected(WorldError.invalid(reason)) }
        guard let snapshot = input, let java = runtimeJava, let server = runtimeServer, let eula = runtimeEula else {
            return rejected(WorldError.invalid("Choose the local Minecraft generator first"))
        }
        var chosen = seed ?? Int64.random(in: .min ... .max)
        if seed == nil, chosen == project?.assembly?.seed { chosen = chosen &+ 1 }
        var config = JigsawRuntimeConfiguration(java: java, server: server, eula: eula)
        config.mode = .natural
        config.seed = chosen
        let configuration = config
        let generate = generator
        let projectID = identifier
        let cancellation = JigsawCancellation()
        runtimeCancellation = cancellation
        let update: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in
                guard let self, self.identifier == projectID, self.busy, self.runtimeCancellation === cancellation else { return }
                self.message = message
            }
        }
        return run("Generating variation") { check in
            return try withoutActuallyEscaping(check) { borrowed in
                let checked: @Sendable () throws -> Void = {
                    try borrowed()
                    try cancellation.check()
                }
                let (assembly, details) = try generate(snapshot, configuration, checked, update)
                try checked()
                try assembly.verified(in: snapshot)
                guard assembly.seed == configuration.seed else { throw WorldError.invalid("The generator returned a different seed") }
                var value = snapshot
                value.assembly = assembly
                let scene = try JigsawScene.prepare(value, check: checked)
                return (value, scene, details)
            }
        } receive: { value in
            self.runtimeCancellation = nil
            try cancellation.check()
            let nextRevision = self.revision &+ 1
            let accept: @MainActor () -> Void = {
                self.project = value.0
                self.revision = nextRevision
                self.preparedScene = (self.revision, value.1)
                self.generationDetails = value.2
                self.runtimeSeed = String(configuration.seed)
                self.clearSelection()
                self.error = ""
                self.message = "Variation ready"
            }
            if let present = self.present {
                let details = Self.resultDetails(value.0, sourceSHA256: self.sourceSHA256, generationDetails: value.2)
                try await present(value.0, value.1, self.identifier, nextRevision, details, accept)
            } else {
                try Task.checkCancellation()
                accept()
            }
        }
    }

    package func clearSelection() {
        selectedInstance = nil
        hoveredInstance = nil
        selectedConnection = nil
        hoveredConnection = nil
    }

    package func closeProject() {
        guard !busy else { return }
        project = nil
        input = nil
        file = nil
        sourceSHA256 = ""
        generationDetails = ""
        findings = []
        error = ""
        message = ""
        identifier = UUID()
        revision &+= 1
        preparedScene = nil
        runtimeSeed = "1"
        view = .orbit
        cancelImportChoice()
        stopBrowsingMinecraftExamples()
        clearSelection()
    }

    package func cancel() {
        if minecraftCatalogWork.running {
            minecraftCatalogWork.cancel()
            minecraftExamplesLoading = false
            minecraftExamplesError = "Loading examples cancelled. Choose Minecraft examples again to retry."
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

    private nonisolated static func prepare(_ value: JigsawProject, digest: Data? = nil, check: @Sendable () throws -> Void) throws -> JigsawPreparedFile {
        let scene = try value.assembly.map { _ in try JigsawScene.prepare(value, check: check) }
        let sha = try digest ?? Data(SHA256.hash(data: JigsawProjectFiles.encode(value, check: check)))
        return JigsawPreparedFile(project: value, scene: scene, sha256: sha.map { String(format: "%02x", $0) }.joined(), findings: value.findings())
    }

    private func install(_ value: JigsawPreparedFile, file: URL? = nil, label: String) async throws {
        let nextRevision = revision &+ 1
        let nextIdentifier = UUID()
        let accept: @MainActor () -> Void = { [self] in
            project = value.project
            input = value.project
            input?.assembly = nil
            self.file = file
            sourceSHA256 = value.sha256
            generationDetails = ""
            findings = value.findings
            revision = nextRevision
            identifier = nextIdentifier
            preparedScene = value.scene.map { (revision, $0) }
            importChoices = []
            pendingPack = nil
            stopBrowsingMinecraftExamples()
            clearSelection()
            view = .orbit
            runtimeSeed = value.project.assembly?.seed.map(String.init) ?? "1"
            error = ""
            message = label
        }
        if let scene = value.scene, let present {
            let details = Self.resultDetails(value.project, sourceSHA256: value.sha256)
            try await present(value.project, scene, nextIdentifier, nextRevision, details, accept)
        } else {
            try Task.checkCancellation()
            accept()
        }
    }

    private nonisolated static func generate(
        _ snapshot: JigsawProject, _ config: JigsawRuntimeConfiguration, _ check: @Sendable () throws -> Void, _ update: @Sendable (String) -> Void
    ) throws -> (JigsawAssembly, String) {
        var generated = snapshot
        generated.generation.naturalPlacement = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/JigsawPreview/" + UUID().uuidString)
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: FileManager.default.temporaryDirectory.path)
        guard ((attributes[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0) >= 30 << 30 else {
            throw WorldError.invalid("Minecraft preview requires 30 GiB of free disk space")
        }
        defer {
            _ = try? JigsawRuntimeScene.retainRun(directory)
            try? FileManager.default.removeItem(at: directory)
        }
        return try withoutActuallyEscaping(check) { borrowed in
            try withoutActuallyEscaping(update) { progress in
                do {
                    let result = try JigsawRuntime.run(
                        generated, configuration: config, destination: directory, check: { try borrowed() }, progress: { progress($0) })
                    let assembly = try JigsawRuntimeScene.capture(result, project: snapshot, check: check)
                    let origin = try assembly.bounds(in: snapshot).lower
                    let details =
                        "Runtime: Minecraft \(JigsawProfile.minecraft)\nServer SHA-256: \(result.serverSHA256)\nJava: \(result.javaVersion)\n"
                        + "Mode: \(result.mode.rawValue)\nOrigin: \(origin.x), \(origin.y), \(origin.z)\nRecipe SHA-256: \(result.projectSHA256)"
                    return (assembly, details)
                } catch is CancellationError { throw CancellationError() } catch {
                    let log = try? JigsawRuntimeScene.retainRun(directory)
                    let reason = error.localizedDescription.replacingOccurrences(of: directory.path, with: "temporary preview")
                    throw WorldError.invalid(reason + (log.map { "\nPreview log: " + $0.path } ?? ""))
                }
            }
        }
    }

    private func rejected(_ error: Error) -> JigsawOperation {
        report(error)
        return JigsawOperation(task: Task { throw error })
    }

    @discardableResult private func run<T: Sendable>(
        _ label: String, work: @escaping @Sendable (@Sendable () throws -> Void) throws -> T,
        receive: @escaping @MainActor (T) async throws -> Void, failure: @escaping @MainActor (Error) -> Void = { _ in }
    ) -> JigsawOperation {
        guard !busy else { return rejected(WorldError.invalid("Wait for the current Jigsaw operation to finish")) }
        busy = true
        startedAt = Date()
        error = ""
        message = label + "…"
        let generation = identifier
        let operation = Task<Void, Error> { [self] in
            defer {
                busy = false
                startedAt = nil
                runtimeCancellation = nil
                task = nil
            }
            do {
                let result = try await worker.runCancellable(work)
                try Task.checkCancellation()
                guard generation == identifier else { throw CancellationError() }
                try await receive(result)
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
}

private struct JigsawPreparedFile: Sendable {
    let project: JigsawProject
    let scene: JigsawScene?
    let sha256: String
    let findings: [JigsawFinding]
}

private enum JigsawOpenedFile: Sendable {
    case project(JigsawPreparedFile)
    case choices([String: Data], [String], Data)
}

private final class JigsawCancellation: Sendable {
    private let cancelled = Mutex(false)
    func cancel() { cancelled.withLock { $0 = true } }
    func check() throws { if cancelled.withLock({ $0 }) { throw CancellationError() } }
}
