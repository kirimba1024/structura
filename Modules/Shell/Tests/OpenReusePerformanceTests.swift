import Assets
import CryptoKit
import Document
import Editing
import Formats
import Metal
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OpenReusePerformanceTests: XCTestCase {
    func testFirstAndWarmOpenKeepTheExactDocumentAndCancelledReplacement() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal device is unavailable") }
        let assets = try LaunchOptions([]).assetURL()
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let input = Data(SHA256.hash(data: try Data(contentsOf: assets))) + Data("Anvil3955, stone, spawn8,30,8".utf8)
        var session: DocumentSession?
        var previous: EditingSession?
        var work: [String: Int] = [:]
        for name in ["resource-open-first", "resource-open-warm"] {
            try await benchmark.measure(
                name, fixture: input, units: 4096, cache: name.hasSuffix("warm") ? "same-session-resources" : "fresh-session-os-cache-uncontrolled",
                budget: 15_000, viewport: "CPU Open ready; no draw or present",
                prepare: {
                    let options = try LaunchOptions([
                        "--no-cache", "--logs", world.appendingPathComponent(UUID().uuidString).path, "--assets", assets.path, "--diagnostics",
                        benchmark.mode.rawValue,
                    ])
                    session = DocumentSession(options: options, issues: IssueLog(directory: nil, mode: benchmark.mode))
                    session?.resourcePacks = []
                    if name.hasSuffix("warm") {
                        session?.open(world)
                        await session?.waitForOpening()
                        previous = try XCTUnwrap(session?.editing)
                    }
                },
                operation: {
                    session?.open(world)
                    await session?.waitForOpening()
                    return try XCTUnwrap(session?.editing, session?.details ?? "Open did not finish")
                },
                verify: { current in
                    let materials = try XCTUnwrap(current.exportMaterials)
                    let atlas = try XCTUnwrap(materials.objects?.atlas)
                    work = [
                        "object_atlas_width": atlas.width, "object_atlas_height": atlas.height, "object_atlas_bytes": atlas.pixels.count,
                        "object_atlas_tiles": atlas.tiles.count, "item_models": materials.objects?.itemTextures.count ?? 0,
                        "resource_issues": materials.resourceIssues.count,
                    ]
                    if let previous { XCTAssertFalse(current === previous) }
                    let column = try await current.document.column(.init(x: 0, z: 0))
                    XCTAssertEqual(column?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
                    let renderer = session?.renderer
                    XCTAssertNotNil(renderer)
                    session?.open(world)
                    session?.cancelOpening()
                    await session?.waitForOpening()
                    XCTAssertTrue(session?.editing === current)
                    XCTAssertTrue(session?.renderer === renderer)
                },
                cleanup: {
                    await session?.shutdown()
                    previous = nil
                    session = nil
                }, counters: { work })
        }
    }
}
