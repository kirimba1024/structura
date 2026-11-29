import AppKit
import Atlas
import AtlasCore
import CryptoKit
import Darwin
import Foundation
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorldAtlasLargeWorldTests: XCTestCase {
    func testFullSavedWorldAndFreshSessionReuseWithinTheDefaultQuota() async throws {
        let environment = ProcessInfo.processInfo.environment
        let samplePrefix = environment["STRUCTURA_ATLAS_PREFIX_ONLY"] == "sample"
        let prefix = samplePrefix || environment["STRUCTURA_ATLAS_PREFIX_ONLY"] == "1"
        guard let source = environment["STRUCTURA_ATLAS_WORLD"], let client = environment["STRUCTURA_ATLAS_CLIENT"],
            let executable = environment["STRUCTURA_ATLAS_BINARY"], let output = environment["STRUCTURA_ATLAS_OUTPUT"]
        else {
            throw XCTSkip("Explicit read-only large-world measurement")
        }
        let world = URL(fileURLWithPath: source)
        let root = URL(fileURLWithPath: output)
        let cache = root.appendingPathComponent("cache")
        let request = WorldAtlasRequest(world: world, client: URL(fileURLWithPath: client), cache: cache)
        try request.validate()
        try AtlasPaths.requireOutside(root, world: world)
        try AtlasPaths.requireOutside(root, world: request.client)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: cache.path) else { throw WorldError.invalid("The cold atlas measurement needs an empty derived cache") }
        defer { try? FileManager.default.removeItem(at: cache) }
        let before = try stamps(world.appendingPathComponent("region"))
        let workerFile = root.appendingPathComponent("worker.json")
        let wrapper = root.appendingPathComponent("worker.py")
        defer {
            try? FileManager.default.removeItem(at: wrapper)
            try? FileManager.default.removeItem(at: workerFile)
        }
        let binaryLiteral = Data(executable.utf8).base64EncodedString()
        let workerLiteral = Data(workerFile.path.utf8).base64EncodedString()
        try
            "#!/usr/bin/env python3\nimport base64,json,os,sys\nbinary=base64.b64decode('\(binaryLiteral)').decode()\nrecord=base64.b64decode('\(workerLiteral)').decode()\nwith open(record,'w') as f: json.dump({'pid':os.getpid(),'command':[binary]+sys.argv[1:]},f)\nos.execv(binary,[binary]+sys.argv[1:])\n"
            .write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        var report: [String: Any] = [
            "status": "running", "pid": getpid(), "world": source, "client": client, "binary": executable, "quota_bytes": request.quotaBytes,
            "source_files": before.count, "source_metadata_sha256": digest(before),
            "scope": "One full cold build and one fresh-session reopen through the utility worker and an offscreen native atlas view.",
        ]
        var cases: [[String: Any]] = []
        var coldKey: String?
        var tilesBeforeWarm: [String: String] = [:]
        try save(report, to: root)
        for name in ["cold", "warm"] {
            let session = DocumentSession(
                options: try LaunchOptions(["--no-cache", "--diagnostics", "off", "--logs", root.appendingPathComponent("logs").path]))
            let host = NSHostingView(
                rootView: WorldAtlasWorkspace(session: session).font(Appearance.body).foregroundStyle(Appearance.ink)
                    .buttonStyle(PixelButtonStyle()).preferredColorScheme(.light).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 960, height: 600)
            host.appearance = NSAppearance(named: .aqua)
            host.layoutSubtreeIfNeeded()
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = usage().cpu
            var phases: [String: Double] = [:]
            var firstImage: Double?
            var firstFrame: Double?
            var lastReport = 0.0
            var checkpoints: [String: Double] = [:]
            var coherent: [String: Any]?
            var coarseCoverage: [String: Any]?
            session.atlas.open(request, executable: wrapper)
            do {
                while session.atlas.running {
                    let elapsed = ProcessInfo.processInfo.systemUptime - start
                    let deadline: Double = name == "cold" && !prefix ? 240 : 30
                    if elapsed >= deadline, samplePrefix { break }
                    guard elapsed < deadline else {
                        throw WorldError.invalid("The large atlas exceeded its measurement deadline")
                    }
                    host.layoutSubtreeIfNeeded()
                    if let phase = session.atlas.progress?.phase.rawValue, phases[phase] == nil { phases[phase] = elapsed }
                    if firstImage == nil,
                        (session.atlas.overview?.knownSourceCells ?? 0) > 0
                            || firstImage == nil
                                && session.atlas.images.values.contains(where: { image in
                                    stride(from: 3, to: image.rgba.count, by: 4).contains { image.rgba[$0] > 0 }
                                })
                    {
                        firstImage = elapsed
                        try await Task.sleep(for: .milliseconds(30))
                        host.layoutSubtreeIfNeeded()
                        try capture(host, scale: 1, to: root.appendingPathComponent(name + "-first-1x.png"))
                        firstFrame = ProcessInfo.processInfo.systemUptime - start
                    }
                    if name == "cold", let progress = session.atlas.progress, progress.phase == .building, let total = progress.total, total > 0 {
                        for percentage in [5, 25, 50] where progress.completed * 100 >= percentage * total && checkpoints[String(percentage)] == nil {
                            checkpoints[String(percentage)] = elapsed
                            try capture(host, scale: 1, to: root.appendingPathComponent("cold-\(percentage)-percent.png"))
                        }
                    }
                    if name == "cold", coherent == nil, let overview = session.atlas.overview {
                        let colored = (0..<overview.width * overview.height).filter { overview.rgba[$0 * 4 + 3] > 0 }
                        let quadrants = Set(
                            colored.map { ($0 % overview.width >= overview.width / 2 ? 1 : 0) + ($0 / overview.width >= overview.height / 2 ? 2 : 0) })
                        coarseCoverage = [
                            "seconds": elapsed, "grid": [overview.width, overview.height], "blocks_per_pixel": overview.step,
                            "colored_pixels": colored.count, "known_source_cells": overview.knownSourceCells, "colored_quadrants": quadrants.count,
                        ]
                        if quadrants.count == 4, colored.count * 100 >= overview.width * overview.height * 70 {
                            coherent = coarseCoverage
                            try await Task.sleep(for: .milliseconds(30))
                            host.layoutSubtreeIfNeeded()
                            try capture(host, scale: 1, to: root.appendingPathComponent("cold-coarse-overview.png"))
                            if prefix { break }
                        }
                    }
                    if elapsed - lastReport >= 1 {
                        report["current"] = [
                            "case": name, "seconds": elapsed, "status": session.atlas.status, "images": session.atlas.images.count,
                            "completed": session.atlas.progress?.completed ?? 0, "total": session.atlas.progress?.total ?? 0,
                        ]
                        try save(report, to: root)
                        lastReport = elapsed
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                if samplePrefix || (prefix && coherent != nil) {
                    let failure = session.atlas.failure
                    session.atlas.cancel()
                    await session.shutdown()
                    await WorldAtlasProcess.waitUntilIdle()
                    let unchanged = try stamps(world.appendingPathComponent("region")) == before
                    XCTAssertTrue(unchanged)
                    XCTAssertNil(failure)
                    report["status"] = coherent == nil ? "coarse-prefix-below-target" : "coarse-prefix-passed"
                    report["coherent_coarse_overview"] = coherent
                    report["last_coarse_coverage"] = coarseCoverage
                    report["first_image_seconds"] = firstImage
                    report["first_offscreen_frame_seconds"] = firstFrame
                    report["scope"] = "Read-only early overview, sampled for up to 30 s or until 70% colored coarse pixels in four quadrants."
                    report["source_metadata_unchanged"] = unchanged
                    report["worker"] = try JSONSerialization.jsonObject(with: Data(contentsOf: workerFile))
                    report["worker_cpu_seconds"] = usage().cpu - cpu
                    report["child_peak_rss_bytes"] = usage().rss
                    if FileManager.default.fileExists(atPath: cache.path) { try FileManager.default.removeItem(at: cache) }
                    report["temporary_cache_removed"] = true
                    try save(report, to: root)
                    return
                }
                await session.atlas.wait()
                let ready = ProcessInfo.processInfo.systemUptime - start
                XCTAssertTrue(session.atlas.canNavigate, session.atlas.status)
                let manifest = try XCTUnwrap(session.atlas.manifest, session.atlas.status)
                let statistics = try XCTUnwrap(session.atlas.statistics)
                XCTAssertEqual(manifest.columns, session.atlas.footprint?.columns)
                XCTAssertNotNil(firstImage)
                XCTAssertNotNil(firstFrame)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(30))
                for scale in [1, 2] { try capture(host, scale: scale, to: root.appendingPathComponent(name + "-complete-\(scale)x.png")) }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
                session.atlas.fit()
                await session.atlas.wait()
                let fitted = session.atlas.viewport
                session.atlas.pan(.init(80, -40))
                session.atlas.zoom(2)
                await session.atlas.wait()
                session.atlas.fit()
                await session.atlas.wait()
                XCTAssertEqual(session.atlas.viewport, fitted)
                XCTAssertFalse(session.atlas.images.isEmpty)
                let stats = try JSONSerialization.jsonObject(with: JSONEncoder().encode(statistics))
                let worker = try JSONSerialization.jsonObject(with: Data(contentsOf: workerFile))
                let cacheBytes = try diskBytes(cache)
                XCTAssertLessThanOrEqual(cacheBytes, request.quotaBytes)
                if name == "cold" {
                    XCTAssertNotNil(coherent, "A colored coarse overview must appear before completion")
                    coldKey = manifest.sourceKey
                    tilesBeforeWarm = try stamps(cache.appendingPathComponent(manifest.sourceKey))
                    XCTAssertGreaterThan(statistics.decodedColumns, 0)
                } else {
                    XCTAssertEqual(manifest.sourceKey, coldKey)
                    XCTAssertEqual(statistics.decodedColumns, 0)
                    XCTAssertGreaterThan(statistics.reusedTiles, 0)
                    XCTAssertEqual(try stamps(cache.appendingPathComponent(manifest.sourceKey)), tilesBeforeWarm)
                }
                var record: [String: Any] = [
                    "case": name, "seconds": ready, "phase_first_seen_seconds": phases, "columns": manifest.columns,
                    "failed": manifest.failed, "not_generated": manifest.notGenerated, "level": manifest.level, "tiles": manifest.tiles.count,
                    "source_key": manifest.sourceKey, "worker": worker, "statistics": stats, "cache_bytes": cacheBytes,
                    "worker_cpu_seconds": usage().cpu - cpu, "child_peak_rss_bytes": usage().rss,
                ]
                record["first_image_seconds"] = firstImage
                record["first_offscreen_frame_seconds"] = firstFrame
                record["progress_frame_seconds"] = checkpoints
                record["coherent_coarse_overview"] = coherent
                cases.append(record)
                report["cases"] = cases
                await session.shutdown()
                await WorldAtlasProcess.waitUntilIdle()
                try save(report, to: root)
            } catch {
                session.atlas.cancel()
                await session.shutdown()
                await WorldAtlasProcess.waitUntilIdle()
                report["status"] = "failed"
                report["failure"] = error.localizedDescription
                try save(report, to: root)
                throw error
            }
        }
        let after = try stamps(world.appendingPathComponent("region"))
        XCTAssertEqual(after, before)
        report["source_metadata_unchanged"] = after == before
        report["status"] = "completed"
        report["current"] = nil
        try FileManager.default.removeItem(at: cache)
        report["temporary_cache_removed"] = true
        try save(report, to: root)
        try FileManager.default.removeItem(at: wrapper)
        try FileManager.default.removeItem(at: workerFile)
    }

    private func capture(_ host: NSView, scale: Int, to file: URL) throws {
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
    }
    private func stamps(_ directory: URL) throws -> [String: String] {
        try Dictionary(
            uniqueKeysWithValues: FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).map { file in
                let value = try FileManager.default.attributesOfItem(atPath: file.path)
                guard let modified = value[.modificationDate] as? Date else { throw WorldError.invalid("Atlas input metadata unavailable") }
                return (file.lastPathComponent, "\(value[.size] ?? 0):\(modified.timeIntervalSince1970):\(value[.systemFileNumber] ?? 0)")
            })
    }
    private func digest(_ values: [String: String]) -> String {
        SHA256.hash(data: Data(values.keys.sorted().map { $0 + ":" + values[$0]! }.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func diskBytes(_ directory: URL) throws -> Int {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            throw WorldError.invalid("Atlas cache unavailable")
        }
        var bytes = 0
        for case let file as URL in files {
            let value = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if value.isRegularFile == true { bytes += value.fileSize ?? 0 }
        }
        return bytes
    }
    private func usage() -> (cpu: Double, rss: Int64) {
        var value = rusage()
        getrusage(RUSAGE_CHILDREN, &value)
        return (
            Double(value.ru_utime.tv_sec + value.ru_stime.tv_sec) + Double(value.ru_utime.tv_usec + value.ru_stime.tv_usec) / 1_000_000, Int64(value.ru_maxrss)
        )
    }
    private func save(_ report: [String: Any], to root: URL) throws {
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: root.appendingPathComponent("result.json"), options: .atomic)
    }
}
