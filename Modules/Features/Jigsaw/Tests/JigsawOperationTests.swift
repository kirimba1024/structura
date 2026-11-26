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
