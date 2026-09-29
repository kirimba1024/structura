import XCTest
@testable import Structura

final class MinecraftClientTests: XCTestCase {
    private func versions(_ names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-versions-\(UUID().uuidString)")
        for version in names {
            let jar = MinecraftClient.jar(version,in: root)
            try FileManager.default.createDirectory(at: jar.deletingLastPathComponent(),withIntermediateDirectories: true)
            try Data([0x50,0x4b]).write(to: jar)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("1.21.20"),withIntermediateDirectories: true)
        return root
    }

    func testAutomaticClientPrefersTheTargetVersionThenTheNewestSameLineRelease() throws {
        let installed = ["26.3","26.3-pre-1","1.12.1","1.21.4","1.21.11","fabric-loader-0.19.5-1.21.1"]
        let sameLine = try versions(installed),exact = try versions(installed+["1.21.1"]),newer = try versions(["1.20.6","26.3","26.10","26.4-snapshot-1"])
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("structura-versions-\(UUID().uuidString)")
        defer { for root in [sameLine,exact,newer] { try? FileManager.default.removeItem(at: root) } }
        XCTAssertEqual(MinecraftClient.automatic(in: sameLine).map(MinecraftClient.version),"1.21.11")
        XCTAssertEqual(MinecraftClient.automatic(in: exact).map(MinecraftClient.version),"1.21.1")
        XCTAssertEqual(MinecraftClient.automatic(in: newer).map(MinecraftClient.version),"26.10")
        XCTAssertNil(MinecraftClient.automatic(in: empty))
    }
}
