import FileIO
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class RegionCompressionMeasurementsTests: XCTestCase {
    private struct Sample: Encodable {
        let level: Int32
        let cpuMilliseconds: Double
        let wallMilliseconds: Double
        let regionBytes: Int
        let externalFiles: Int
        let externalBytes: Int
    }

    private struct Operation: Encodable {
        let layout: String
        let inputChunks: Int
        let inputBytes: Int
        let samples: [[Sample]]
        let maxCompressedChunkBytes: [Int32: Int]
    }

    private struct Region: Encodable {
        let corpus: String
        let name: String
        let sourceBytes: Int
        let sourceSHA256: String
        let sourceChunks: Int
        let operations: [Operation]
    }

    private struct Report: Encodable {
        let processID: Int32
        let regions: [Region]
    }

    func testCompareNativeRegionPreparationAtZlibLevelsOneAndSix() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        let local = URL(fileURLWithPath: try XCTUnwrap(environment["STRUCTURA_COMPRESSION_WORLD"]))
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["STRUCTURA_PERFORMANCE_OUTPUT"]))
        let native = try TestResources.repositoryURL("fixtures/vanilla-server/1.21.1-r3")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("structura-compression-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let empty = scratch.appendingPathComponent("empty-region")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        var reports: [Region] = []
        for (corpus, world, names) in [
            ("vanilla-1.21.1-r3", native, ["r.0.0.mca", "r.1.0.mca"]),
            ("world-a", local, ["r.8.5.mca", "r.0.0.mca", "r.-1.-3.mca"]),
        ] {
            let reader = AnvilReader(world: world)
            let regions = try reader.regionFiles()
            for name in names {
                let region = try XCTUnwrap(regions.first(where: { $0.file.lastPathComponent == name }), name)
                reports.append(try compare(corpus: corpus, region: region, reader: reader, empty: empty, scratch: scratch))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try encoder.encode(Report(processID: ProcessInfo.processInfo.processIdentifier, regions: reports))
        try data.write(to: output.appendingPathComponent("region-compression.json"), options: .atomic)
    }

    private func compare(corpus: String, region: AnvilRegion, reader: AnvilReader, empty: URL, scratch: URL) throws -> Region {
        let digest = try XCTUnwrap(DurableFile.digest(region.file))
        let bytes = try XCTUnwrap(region.file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let columns = try region.columns().sorted()
        XCTAssertFalse(columns.isEmpty)
        var contents: [ColumnAddress: Data] = [:]
        var sourceDigests: [ColumnAddress: Data] = [:]
        var decodedBytes = 0
        for column in columns {
            let source = try XCTUnwrap(reader.source(column))
            XCTAssertFalse(source.external, "The selected input regions have no external chunks")
            let payload = try AnvilReader.payload(source)
            decodedBytes += payload.count
            guard decodedBytes <= 128 << 20 else { throw WorldError.invalid("The compression measurement exceeds its decoded input budget") }
            contents[column] = payload
            sourceDigests[column] = source.digest
        }
        var operations = [try measure("compact", changes: contents, source: contents, original: [:], target: empty, scratch: scratch)]
        if columns.count > 64 {
            let selected = (0..<64).map { columns[$0 * columns.count / 64] }
            let changes = Dictionary(uniqueKeysWithValues: try selected.map { ($0, try XCTUnwrap(contents[$0])) })
            operations.append(
                try measure("replace-64", changes: changes, source: contents, original: sourceDigests, target: reader.regions, scratch: scratch))
        }
        XCTAssertEqual(try DurableFile.digest(region.file), digest)
        return Region(
            corpus: corpus, name: region.file.lastPathComponent, sourceBytes: bytes,
            sourceSHA256: digest.map { String(format: "%02x", $0) }.joined(), sourceChunks: columns.count, operations: operations)
    }

    private func measure(
        _ layout: String, changes: [ColumnAddress: Data], source: [ColumnAddress: Data], original: [ColumnAddress: Data], target: URL, scratch: URL
    ) throws -> Operation {
        let orders: [[Int32]] = [[1, 6], [6, 1], [1, 6], [6, 1]]
        var observations: [[Sample]] = []
        var largest: [Int32: Int] = [:]
        for (index, order) in orders.enumerated() {
            var pair: [Sample] = []
            for level in order {
                let startCPU = ScenarioBenchmark.cpuTime()
                let start = ProcessInfo.processInfo.systemUptime
                let writes = try AnvilWriter.prepare(changes, to: target, compressionLevel: level)
                let wall = (ProcessInfo.processInfo.systemUptime - start) * 1000
                let cpu = ScenarioBenchmark.cpuTime() - startCPU
                let regions = writes.filter { $0.file.pathExtension == "mca" }
                XCTAssertEqual(regions.count, 1)
                let region = try XCTUnwrap(try XCTUnwrap(regions.first).data)
                let external = writes.filter { $0.file.pathExtension == "mcc" }.compactMap(\.data)
                pair.append(
                    Sample(
                        level: level, cpuMilliseconds: cpu, wallMilliseconds: wall, regionBytes: region.count,
                        externalFiles: external.count, externalBytes: external.reduce(0) { $0 + $1.count }))
                if index == 0 {
                    largest[level] = try verify(writes, source: source, changes: changes, original: original, scratch: scratch, externalCount: external.count)
                }
            }
            observations.append(pair)
        }
        return Operation(
            layout: layout, inputChunks: changes.count, inputBytes: changes.values.reduce(0) { $0 + $1.count }, samples: observations,
            maxCompressedChunkBytes: largest)
    }

    private func verify(
        _ writes: [FileWrite], source: [ColumnAddress: Data], changes: [ColumnAddress: Data], original: [ColumnAddress: Data], scratch: URL,
        externalCount: Int
    ) throws -> Int {
        let world = scratch.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        try FileManager.default.createDirectory(at: reader.regions, withIntermediateDirectories: true)
        for write in writes {
            if let data = write.data {
                let file = reader.regions.appendingPathComponent(write.file.lastPathComponent)
                try data.write(to: file)
                XCTAssertEqual(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, data.count)
            }
        }
        let region = try XCTUnwrap(try reader.regionFiles().first)
        let columns = try region.columns()
        XCTAssertEqual(Set(columns), Set(source.keys))
        var largest = 0
        var observedExternal = 0
        for column in columns {
            let record = try XCTUnwrap(reader.source(column))
            let decoded = try AnvilReader.payload(record)
            XCTAssertTrue(decoded == source[column], "NBT bytes differ for \(column)")
            if changes[column] != nil {
                largest = max(largest, record.payload.count)
                if record.external { observedExternal += 1 }
            } else {
                XCTAssertEqual(record.digest, original[column])
            }
        }
        XCTAssertEqual(observedExternal, externalCount)
        return largest
    }
}
