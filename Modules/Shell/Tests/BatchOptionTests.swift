import Batch
import Minecraft
import XCTest

final class BatchOptionTests: XCTestCase {
    func testReplaceSourceAndDestinationResolveTheSameExactState() throws {
        let request = try request("replace", ["--from", "oak_log", "--block", "oak_log"])
        XCTAssertEqual(request.matching, request.state)
        XCTAssertEqual(request.matching?.properties["axis"], "y")
        let horizontal = try self.request("replace", ["--from", "oak_log[axis=x]", "--block", "stone"])
        XCTAssertEqual(horizontal.matching?.properties["axis"], "x")
        XCTAssertThrowsError(try self.request("replace", ["--from", "oak_log[axis=bad]", "--block", "stone"]))
    }

    func testCommandsRejectOptionsWhoseEffectWouldBeIgnored() {
        for (command, options) in [
            ("convert", ["--radius", "8"]),
            ("convert", ["--selection", "0,0,0:1,1,1"]),
            ("analyze", ["--block", "glass"]),
            ("export", ["--nbt-path", "Health"]),
            ("fill", ["--from", "dirt"]),
            ("erode", ["--block", "glass"]),
            ("cleanup", ["--minimum-part", "8"]),
            ("prepare", ["--connectivity", "6"]),
            ("recover-draft", ["--source-data-version", "3955"]),
        ] {
            XCTAssertThrowsError(try request(command, options)) { error in
                XCTAssertTrue(error.localizedDescription.contains(options[0]), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains(command), error.localizedDescription)
            }
        }
    }

    func testSupportedOptionsStayWithTheirCommand() throws {
        XCTAssertEqual(try request("dilate", ["--radius", "8", "--block", "glass"]).radius, 8)
        XCTAssertEqual(try request("erode", ["--radius", "8"]).radius, 8)
        XCTAssertEqual(try request("replace", ["--from", "dirt", "--block", "glass"]).matching?.name, "minecraft:dirt")
        let filter = try request("components", ["--connectivity", "6", "--minimum-part", "3", "--maximum-parts", "2"])
        XCTAssertEqual(filter.connectivity, 6)
        XCTAssertEqual(filter.minimumPart, 3)
        XCTAssertEqual(filter.maximumParts, 2)
        XCTAssertEqual(try request("set-nbt", ["--nbt-path", "Health", "--nbt-value", "20f"]).nbtValue, "20f")
        let converted = try request("convert", ["--allow-loss", "--source-data-version", "3955", "--target-data-version", String(MinecraftTarget.dataVersion)])
        XCTAssertFalse(converted.strict)
        XCTAssertEqual(converted.sourceDataVersion, 3955)
        XCTAssertEqual(try request("analyze", ["--assets", "client.jar", "--pack", "pack.zip"]).packs.count, 1)
        XCTAssertFalse(try request("export", ["--allow-loss"]).strict)
    }

    func testAnalyzeDoesNotSilentlyIgnorePacksWithoutAClient() {
        XCTAssertThrowsError(try request("analyze", ["--pack", "pack.zip"]))
    }

    func testRepeatedLossFlagIsRejectedLikeOtherSingleOptions() {
        XCTAssertThrowsError(try request("convert", ["--allow-loss", "--allow-loss"]))
    }

    func testPackLimitCannotFallThroughToAnIgnoredOption() {
        let options = ["--assets", "client.jar"] + (0..<9).flatMap { ["--pack", "pack\($0).zip"] }
        XCTAssertThrowsError(try request("analyze", options))
        XCTAssertThrowsError(try request("export", ["--pack"]))
    }

    private func request(_ command: String, _ options: [String]) throws -> BatchRequest {
        try BatchRequest([command, "--input", "source.nbt", "--output", "target.nbt"] + options)
    }
}
