import Assets
import CryptoKit
import Diagnostics
import Document
import Foundation
import Meshing
import Metal
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Rendering
@testable import Shell

@MainActor final class LoadedPreviewFrameMeasurementsTests: XCTestCase {
    func testR512LargePreviewCompletedFrameCosts() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_OPENING_WORLD"], let destination = environment["STRUCTURA_PERFORMANCE_OUTPUT"] else {
            throw XCTSkip("Set a read-only world and an output directory for loaded preview frame measurements")
        }
        let world = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: destination).standardizedFileURL.resolvingSymlinksInPath()
        guard !output.pathComponents.starts(with: world.pathComponents) else {
            throw WorldError.invalid("Frame measurements must stay outside their source world")
        }
        let run = Int(environment["STRUCTURA_FRAME_MEASUREMENT_ROUND"] ?? "0") ?? 0
        let scratch = output.appendingPathComponent("scene-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            try await self.exercise(world: world, output: scratch, run: run)
        }
        var report: [String: Any]
        switch outcome {
        case .success(let value): report = try XCTUnwrap(JSONSerialization.jsonObject(with: value) as? [String: Any])
        case .failure(let error): report = ["error": error.localizedDescription]
        }
        report["status"] = (try? outcome.get()) == nil ? "failed" : "complete"
        report["pid"] = ProcessInfo.processInfo.processIdentifier
        report["world"] = world.path
        report["round"] = run
        report["thermal_before"] = thermal
        report["thermal_after"] = ProcessInfo.processInfo.thermalState.rawValue
        report["memory"] = memory.fields
        report["memory_after_shutdown"] = ProcessMemory.read()?.fields as Any? ?? NSNull()
        report["scope"] =
            "Release, normal diagnostics, read-only R512, camera update, production session tick and MetalViewport sceneFrame through GPU completion; sequential offscreen frames, no display present or live FPS claim"
        report["sampling"] = "Eight warmup and forty measured frames per case; p95 is descriptive within each independent process; no p99 claim"
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        try data.write(to: output.appendingPathComponent("loaded-preview-frames-\(ProcessInfo.processInfo.processIdentifier).json"), options: .atomic)
        _ = try outcome.get()
        XCTAssertEqual(memory.unavailableSamples, 0)
        XCTAssertFalse(memory.samplingCancelled)
        XCTAssertLessThan(try XCTUnwrap(memory.maximumFootprintBytes), UInt64(4) << 30)
    }

    private func exercise(world: URL, output: URL, run: Int) async throws -> Data {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let driver = try await FullRouteMeasurementDriver(world: world, materials: materials, output: output, width: 1920, height: 1080)
        do {
            let session = driver.session
            let editing = driver.editing
            let initial = await editing.document.status()
            var camera = session.camera
            camera.position.x = floor(camera.position.x / 16) * 16 + 8
            camera.position.z = floor(camera.position.z / 16) * 16 + 8
            camera.position.y = min(Double(editing.height.maximum - 48), max(Double(editing.height.minimum + 48), camera.position.y + 32))
            camera.yaw = 0
            camera.pitch = 16
            camera.keys = []
            session.camera = camera
            session.viewOptions.dayTime = 6000
            session.viewOptions.savedLighting = true
            session.viewOptions.clouds = true
            session.viewOptions.weatherMode = .clear
            try await driver.waitForInitialTerrain()
            let coordinator = try XCTUnwrap(session.coordinator)
            let terrain = await coordinator.statistics()
            guard terrain.loaded >= 1024, !driver.hasWindow else { throw WorldError.invalid("The headless R512 scene is not ready") }
            _ = try await driver.draw(action: "Initial scene")
            let baseline = digest(driver.texture)
            let origin = BlockPosition(x: Int(camera.position.x) - 32, y: Int(camera.position.y) - 24, z: Int(camera.position.z) + 24)
            let columns =
                [
                    "wall_ms", "submission_ms", "process_cpu_ms", "encoding_cpu_ms", "gpu_ms", "sort_cpu_ms", "encode_wall_ms",
                    "request_to_complete_ms",
                    "gpu_completion_callback_ms", "visible_columns", "draw_calls", "quads",
                ] + FrameStage.allCases.map { "stage_" + $0.rawValue + "_ms" }
            var cases: [[String: Any]] = []
            let kinds = run.isMultiple(of: 2) ? ["world", "opaque", "transparent", "layers"] : ["layers", "transparent", "opaque", "world"]
            for kind in kinds {
                var geometry: [String: Any] = [:]
                let prepare = ProcessInfo.processInfo.systemUptime
                let prepareCPU = ScenarioBenchmark.cpuTime()
                weak var resource: PreparedPreview.Resource?
                if kind != "world" {
                    let value = try await Task.detached {
                        let value = try previewAuditValue(size: SIMD3(64, 16, 64), kind: kind == "opaque" ? "dense" : "transparent")
                        guard kind == "layers" else { return value }
                        let indices = value.indices.enumerated().map { index, state in index / value.size.x % value.size.z % 4 == 0 ? state : 0 }
                        return BlockClipboard(
                            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: indices,
                            objects: value.objects, entities: value.entities)
                    }.value
                    editing.retainClipboard(value)
                    try editing.preparePlacement(stamping: false, followCursor: false, origin: origin)
                    await editing.waitForAction()
                    await editing.placementBodyWork.wait()
                    await editing.previewWork.wait()
                    await editing.placementBodyWork.wait()
                    guard editing.previewFailure == nil, editing.presentedPreview?.edit != nil,
                        let ready = editing.presentedPreview?.render, let render = driver.renderer.resolvePreview(ready)
                    else { throw WorldError.invalid("The \(kind) preview is unavailable: \(editing.previewDetail)") }
                    resource = ready.resource
                    geometry = [
                        "cells": value.indices.count, "extent": [value.size.x, value.size.y, value.size.z],
                        "opaque_vertices": render.geometry?.count ?? 0, "blend_faces": render.translucent?.count ?? 0, "render_bytes": render.byteCount,
                    ]
                    if kind != "opaque", (render.translucent?.count ?? 0) == 0 { throw WorldError.invalid("The transparent fixture has no blended faces") }
                }
                let preparation: [String: Any] = [
                    "wall_ms": (ProcessInfo.processInfo.systemUptime - prepare) * 1000,
                    "process_cpu_ms": ScenarioBenchmark.cpuTime() - prepareCPU,
                ]
                for moving in [false, true] {
                    var samples: [[Double]] = []
                    for index in 0..<48 {
                        var pose = camera
                        if moving {
                            let phase = Double(index) * 0.17
                            pose.position.x += sin(phase) * 2
                            pose.position.z += cos(phase) * 2
                            pose.yaw += sin(phase) * 2
                        }
                        let began = ProcessInfo.processInfo.systemUptime
                        let cpu = ScenarioBenchmark.cpuTime()
                        session.camera = pose
                        let frame = try await driver.draw(action: kind + (moving ? " moving" : " stationary"))
                        let processCPU = ScenarioBenchmark.cpuTime() - cpu
                        let frames = await driver.renderer.recordedFrames(since: frame.requestedAt)
                        guard let sample = frames.last, let timing = sample.timing,
                            let encoded = timing.encodingStartedAt, let committed = timing.commitFinishedAt,
                            let finished = timing.gpuFinishedAt, let callback = timing.completionRecordedAt,
                            let gpu = frame.gpuMilliseconds, let encodingCPU = sample.encodingCPU, let sorting = sample.transparencySortCPU
                        else { throw WorldError.invalid("The completed frame has incomplete timing evidence") }
                        if index >= 8 {
                            samples.append(
                                [
                                    (frame.completedAt - began) * 1000,
                                    ((frame.submittedAt ?? frame.completedAt) - began) * 1000,
                                    processCPU, encodingCPU, gpu, sorting, (committed - encoded) * 1000,
                                    (frame.completedAt - frame.requestedAt) * 1000, (callback - finished) * 1000,
                                    Double(sample.visibleColumns), Double(sample.drawCalls), Double(sample.quads),
                                ] + FrameStage.allCases.map { sample[$0] })
                        }
                    }
                    let image = digest(driver.texture)
                    if kind != "world" { XCTAssertNotEqual(image, baseline) }
                    let summaries = Dictionary(
                        uniqueKeysWithValues: columns.enumerated().map { index, name in
                            (name, previewAuditDistribution(samples.map { $0[index] }))
                        })
                    cases.append([
                        "kind": kind, "moving": moving, "geometry": geometry, "preparation": preparation, "columns": columns,
                        "samples": samples, "summary": summaries, "pixel_sha256": image,
                        "memory": ProcessMemory.read()?.fields as Any? ?? NSNull(),
                    ])
                }
                editing.cancel()
                await editing.waitForAction()
                await editing.previewWork.wait()
                await editing.placementBodyWork.wait()
                session.camera = camera
                _ = try await driver.draw(action: kind + " Cancel")
                XCTAssertNil(resource)
                let status = await editing.document.status()
                XCTAssertEqual(status.revision, initial.revision)
                XCTAssertEqual(status.isDirty, initial.isDirty)
                XCTAssertEqual(status.canUndo, initial.canUndo)
                XCTAssertEqual(status.canRedo, initial.canRedo)
            }
            let final = await coordinator.statistics()
            XCTAssertEqual(final.products.meshBuilds, terrain.products.meshBuilds)
            XCTAssertEqual(final.loaded, terrain.loaded)
            let report: [String: Any] = [
                "device": driver.texture.device.name, "resolution": [1920, 1080], "loaded_columns": terrain.loaded,
                "terrain_mesh_builds": terrain.products.meshBuilds, "mesh_builds_after": final.products.meshBuilds,
                "camera": [camera.position.x, camera.position.y, camera.position.z], "yaw": camera.yaw, "pitch": camera.pitch,
                "preview_origin": [origin.x, origin.y, origin.z], "cases": cases, "frames": driver.frames.count,
                "clouds": true, "day_time": 6000, "weather": "clear", "diagnostics": "normal",
            ]
            await driver.close()
            return try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        } catch {
            await driver.close()
            throw error
        }
    }

    private func digest(_ texture: any MTLTexture) -> String {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return SHA256.hash(data: Data(pixels)).map { String(format: "%02x", $0) }.joined()
    }
}
