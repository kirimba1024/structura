import Foundation
import Jigsaw
import JigsawCore
import Synchronization
import WorldModel
import XCTest

@MainActor final class JigsawOperationTests: XCTestCase {
    func testSeedsUseOneImmutableRecipeAndPublishOnlyAcceptedResultMetadata() async throws {
        let example = try JigsawExample.preparedProject(id: "structura:example")
        let baseline = try XCTUnwrap(example.assembly)
        let requests = Mutex<[Int64]>([])
        let workspace = JigsawWorkspace(generator: { input, config, check, _ in
            try check()
            XCTAssertNil(input.assembly)
            XCTAssertEqual(input.parts, example.parts)
            requests.withLock { $0.append(config.seed) }
            var assembly = baseline
            assembly.seed = config.seed
            return (assembly, "Runtime: test\nOrigin: 0, 80, 0")
        })
        try await workspace.openExample().value
        configure(workspace)
        let fingerprint = workspace.sourceSHA256
        try await workspace.generateAssembly(seed: 42).value
        let first = workspace.project?.assembly
        workspace.runtimeSeed = "99"
        XCTAssertEqual(workspace.project?.assembly?.seed, 42)
        XCTAssertTrue(workspace.variationDetails.contains("Seed: 42"))
        try await workspace.generateAssembly(seed: 99).value
        try await workspace.generateAssembly(seed: 42).value
        XCTAssertEqual(requests.withLock { $0 }, [42, 99, 42])
        XCTAssertEqual(workspace.project?.assembly, first)
        XCTAssertEqual(workspace.sourceSHA256, fingerprint)
        XCTAssertEqual(workspace.project?.parts, example.parts)
        XCTAssertEqual(workspace.runtimeSeed, "42")
        try await workspace.generateAssembly().value
        XCTAssertNotEqual(workspace.project?.assembly?.seed, 42)
        XCTAssertEqual(requests.withLock { $0.count }, 4)
        XCTAssertEqual(workspace.sourceSHA256, fingerprint)
    }

    func testFailedGenerationKeepsThePreviousGeometrySeedAndSelection() async throws {
        let workspace = JigsawWorkspace(generator: { _, _, _, _ in throw WorldError.invalid("Generator failed") })
        try await workspace.openExample().value
        configure(workspace)
        workspace.selectedInstance = "hall"
        let previous = workspace.project
        let previousScene = try await workspace.prepareScene()
        let details = workspace.variationDetails
        do {
            try await workspace.generateAssembly(seed: 17).value
            XCTFail("Generation must fail")
        } catch {}
        XCTAssertEqual(workspace.project, previous)
        XCTAssertEqual(workspace.selectedInstance, "hall")
        XCTAssertEqual(workspace.variationDetails, details)
        XCTAssertEqual(workspace.error, "Generator failed")
        XCTAssertFalse(workspace.busy)
        let retained = try await workspace.prepareScene()
        XCTAssertEqual(retained.connections, previousScene.connections)
    }

    func testRepeatedRequestsCannotQueueGeneratorsAndStopRejectsALateResult() async throws {
        let example = try JigsawExample.preparedProject(id: "structura:example")
        let baseline = try XCTUnwrap(example.assembly)
        let calls = Mutex(0)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let workspace = JigsawWorkspace(generator: { _, config, _, progress in
            calls.withLock { $0 += 1 }
            _ = gate.wait(timeout: .now() + 3)
            progress("Late progress")
            var assembly = baseline
            assembly.seed = config.seed
            return (assembly, "Late result")
        })
        try await workspace.openExample().value
        configure(workspace)
        let previous = workspace.project
        let previousScene = try await workspace.prepareScene()
        let identity = workspace.identifier
        let pending = workspace.generateAssembly(seed: 42)
        for _ in 0..<10 {
            do {
                try await workspace.generateAssembly().value
                XCTFail("Busy generation must be rejected")
            } catch {}
        }
        let deadline = Date(timeIntervalSinceNow: 3)
        while calls.withLock({ $0 }) == 0, workspace.busy, Date() < deadline { await Task.yield() }
        XCTAssertEqual(calls.withLock { $0 }, 1)
        workspace.cancel()
        gate.signal()
        do {
            try await pending.value
            XCTFail("A cancelled generator must not publish its result")
        } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        XCTAssertLessThanOrEqual(calls.withLock { $0 }, 1)
        XCTAssertEqual(workspace.project, previous)
        XCTAssertEqual(workspace.identifier, identity)
        XCTAssertFalse(workspace.busy)
        XCTAssertEqual(workspace.generationDetails, "")
        let retained = try await workspace.prepareScene()
        XCTAssertEqual(retained.connections, previousScene.connections)
    }

    func testStopCancelsPresentationAfterTheGeneratorReturns() async throws {
        let example = try JigsawExample.preparedProject(id: "structura:example")
        let baseline = try XCTUnwrap(example.assembly)
        let workspace = JigsawWorkspace(generator: { _, configuration, _, _ in
            var assembly = baseline
            assembly.seed = configuration.seed
            return (assembly, "Runtime: fixture")
        })
        try await workspace.openExample().value
        configure(workspace)
        let previous = workspace.project
        workspace.present = { [weak workspace] _, _, _, _, _, accept in
            workspace?.cancel()
            try Task.checkCancellation()
            accept()
        }
        do {
            try await workspace.generateAssembly(seed: 42).value
            XCTFail("Stop must prevent accepting the prepared assembly")
        } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        XCTAssertEqual(workspace.project, previous)
        XCTAssertTrue(workspace.generationDetails.isEmpty)
        XCTAssertFalse(workspace.busy)
    }

    func testKnownRecipeErrorsBlockGenerationWhileThePreparedSceneAndWarningsStayAvailable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try JigsawExample.preparedProject(id: "structura:example")
        let baseline = try XCTUnwrap(valid.assembly)
        let requests = Mutex<[Int64]>([])
        let workspace = JigsawWorkspace(generator: { _, config, check, _ in
            try check()
            requests.withLock { $0.append(config.seed) }
            var assembly = baseline
            assembly.seed = config.seed
            return (assembly, "Runtime: fixture")
        })
        configure(workspace)
        func open(_ project: JigsawProject, name: String) async throws {
            let source = root.appendingPathComponent(name + ".structurajigsaw")
            _ = try JigsawProjectFiles.save(project, to: source, expected: nil)
            try await workspace.open(source).value
            let scene = try await workspace.prepareScene()
            XCTAssertFalse(scene.blocks.indices.isEmpty)
        }

        var invalid = valid
        invalid.generation.startPool = "structura:missing"
        try await open(invalid, name: "invalid")
        let reason = try XCTUnwrap(workspace.findings.first(where: { $0.location == "Start pool" && $0.severity == "error" })?.message)
        XCTAssertEqual(workspace.generationUnavailable, reason)
        let previous = workspace.variationDetails
        for seed in [nil, Int64(42)] {
            do {
                try await workspace.generateAssembly(seed: seed).value
                XCTFail("A known recipe error must prevent a runtime request")
            } catch { XCTAssertEqual(error.localizedDescription, reason) }
        }
        XCTAssertTrue(requests.withLock { $0.isEmpty })
        XCTAssertEqual(workspace.variationDetails, previous)
        XCTAssertEqual(workspace.project?.assembly, baseline)

        var warning = valid
        warning.extraResources["data/structura/tags/function/fixture.json"] = Data("{\"values\":[]}".utf8)
        try await open(warning, name: "warning")
        XCTAssertTrue(workspace.findings.contains { $0.location == "Imported resources" && $0.severity == "warning" })
        XCTAssertNil(workspace.generationUnavailable)
        try await workspace.generateAssembly(seed: 42).value
        try await open(valid, name: "valid")
        XCTAssertNil(workspace.generationUnavailable)
        try await workspace.generateAssembly(seed: 99).value
        XCTAssertEqual(requests.withLock { $0 }, [42, 99])
    }

    func testMissingRuntimeNeverPreventsOpeningAPreparedAssembly() async throws {
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        let previous = workspace.project
        XCTAssertNotNil(workspace.generationUnavailable)
        do {
            try await workspace.generateAssembly().value
            XCTFail("Missing runtime must be explained")
        } catch {}
        XCTAssertEqual(workspace.project, previous)
        let scene = try await workspace.prepareScene()
        XCTAssertGreaterThan(scene.blocks.indices.count, 0)
    }

    private func configure(_ workspace: JigsawWorkspace) {
        workspace.runtimeJava = URL(fileURLWithPath: "/unused/java")
        workspace.runtimeServer = URL(fileURLWithPath: "/unused/server.jar")
        workspace.runtimeEula = URL(fileURLWithPath: "/unused/eula.txt")
    }
}
