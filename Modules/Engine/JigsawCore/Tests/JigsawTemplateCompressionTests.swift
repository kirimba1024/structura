import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawTemplateCompressionTests: XCTestCase {
    func testRawTemplateExportsAsGzipForDatapackAndModWithoutChangingTheProject() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = try rawTemplate()
        let source = directory.appendingPathComponent("original.nbt")
        try raw.write(to: source)
        let project = try makeProject(template: Data(contentsOf: source))
        let fingerprint = project.parts[0].fingerprint
        let projectFile = directory.appendingPathComponent("project.structurajigsaw")
        _ = try JigsawProjectFiles.save(project, to: projectFile, expected: nil)
        for modResources in [false, true] {
            let destination = directory.appendingPathComponent(modResources ? "mod" : "pack")
            _ = try JigsawProjectFiles.export(project, to: destination, modResources: modResources)
            let path = (modResources ? "src/main/resources/" : "") + "data/demo/structure/part.nbt"
            let file = destination.appendingPathComponent(path)
            XCTAssertTrue(try Data(contentsOf: file).starts(with: [0x1f, 0x8b]))
            XCTAssertEqual(try gunzip(file), raw)
        }
        let reopened = try JigsawProjectFiles.read(projectFile).0
        XCTAssertEqual(reopened.parts[0].template, raw)
        XCTAssertEqual(reopened.parts[0].fingerprint, fingerprint)
        XCTAssertEqual(project.parts[0].template, raw)
        XCTAssertEqual(try Data(contentsOf: source), raw)
    }

    func testExistingGzipHeaderAndPayloadAreExportedByteForByte() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = try rawTemplate()
        var compressed = try Deflater.encode(raw, gzip: true)
        compressed.replaceSubrange(4..<8, with: [0x78, 0x56, 0x34, 0x12])
        let project = try makeProject(template: compressed)
        _ = try JigsawProjectFiles.export(project, to: directory)
        let file = directory.appendingPathComponent("data/demo/structure/part.nbt")
        XCTAssertEqual(try Data(contentsOf: file), compressed)
        XCTAssertEqual(try gunzip(file), raw)
        XCTAssertEqual(project.parts[0].template, compressed)
    }

    func testRawImportedPackIsNormalizedOnlyInTheNewExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = try rawTemplate()
        let source = directory.appendingPathComponent("source")
        _ = try JigsawProjectFiles.export(makeProject(template: raw), to: source)
        let original = source.appendingPathComponent("data/demo/structure/part.nbt")
        try raw.write(to: original)
        let imported = try JigsawPackImport.pack(source, structure: "demo:main")
        XCTAssertEqual(imported.parts[0].template, raw)
        let output = directory.appendingPathComponent("output")
        _ = try JigsawProjectFiles.export(imported, to: output)
        XCTAssertEqual(try gunzip(output.appendingPathComponent("data/demo/structure/part.nbt")), raw)
        XCTAssertEqual(try Data(contentsOf: original), raw)
        XCTAssertEqual(imported.parts[0].template, raw)
    }

    private func makeProject(template: Data) throws -> JigsawProject {
        var project = JigsawProject(id: "demo:main")
        try project.put(JigsawPart(id: "demo:part", template: template))
        project.pools = [JigsawPool(id: "demo:start", elements: [JigsawPoolElement(template: "demo:part")])]
        project.generation.startPool = "demo:start"
        return project
    }

    private func rawTemplate() throws -> Data {
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(block, spongeVersion: nil) else { throw WorldError.invalid("Expected a template compound") }
        fields["mod:wide"] = .long(9_007_199_254_740_993)
        fields["mod:typed_empty"] = .list(type: 1, [])
        fields["mod:bytes"] = .bytes(Data([0xff, 1, 0]))
        var raw = try NBTWriter.encode(.compound(fields))
        raw.replaceSubrange(1..<3, with: [0, 4] + Array("Part".utf8))
        return raw
    }

    private func gunzip(_ file: URL) throws -> Data {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc", file.path]
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        return data
    }
}
