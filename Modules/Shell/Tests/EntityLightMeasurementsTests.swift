import Assets
import Document
import Editing
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest

@MainActor final class EntityLightMeasurementsTests: XCTestCase {
    private actor Capture {
        var geometry: PreviewGeometry?
        func accept(_ value: PreviewGeometry?) { if let value { geometry = value } }
    }

    func testColumnAndStationaryPreviewCostForOwnerAndNeighborLight() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        var cases: [[String: Any]] = []
        for crossing in [false, true] {
            let fixture = try EntityLightFixture(passengerX: crossing ? 16.25 : 8.25, passengers: 16)
            let world = try await Task.detached { try fixture.makeWorld() }.value
            defer { try? FileManager.default.removeItem(at: world) }
            let store = WorldStore(world: world)
            let products = TerrainProducts(world: world, materials: materials, store: store)
            let document = WorldDocument(world: world) { try await store.documentSource($0) }
            let capture = Capture()
            let editing = EditingSession(
                document: document,
                showPreview: { value in
                    await capture.accept(value)
                    return nil
                }, changed: { _ in })
            editing.exportMaterials = materials
            await editing.previewWork.wait()
            let stored = try await document.column(fixture.owner)
            let source = try XCTUnwrap(stored?.entities.first)
            let rotated = try XCTUnwrap(WorldEntity.read(.list(type: 10, [EntityTransform.rotation(source.data, yaw: 15, pitch: 0)])).first)
            let proposal = EditProposal.entity(EntityTransformPlan(before: source, after: rotated, label: "Rotate entities"))
            var columns: [Double] = []
            var previews: [Double] = []
            var packet: TerrainPacket?
            for index in 0..<45 {
                let start = ProcessInfo.processInfo.systemUptime
                let prepared = try await products.prepare(fixture.owner)
                let ready = ProcessInfo.processInfo.systemUptime
                packet = try XCTUnwrap(prepared).packet
                editing.replacePreview(proposal, accepting: nil)
                await editing.previewWork.wait()
                let finished = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(editing.previewFailure)
                if index >= 5 {
                    columns.append((ready - start) * 1000)
                    previews.append((finished - ready) * 1000)
                }
            }
            let captured = await capture.geometry
            let geometry = try XCTUnwrap(captured)
            let last = try XCTUnwrap(packet)
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let terrain = try await renderer.prepareIsolation([last])
            let preview = try await renderer.preparePreview(geometry)
            let statistics = await products.statistics()
            let sortedColumns = columns.sorted()
            let sortedPreviews = previews.sorted()
            cases.append([
                "case": crossing ? "neighbor" : "owner", "entities": fixture.entities.count,
                "column_median_ms": sortedColumns[20], "column_p95_ms": sortedColumns[37],
                "preview_median_ms": sortedPreviews[20], "preview_p95_ms": sortedPreviews[37],
                "column_samples_ms": columns, "preview_samples_ms": previews,
                "source_reads": statistics.sourceReads, "source_reuse": statistics.sourceReuse, "decodes": statistics.decodes,
                "mesh_builds": statistics.meshBuilds, "packet_bytes": last.byteCount, "packet_resident_bytes": last.residentByteCount,
                "object_quad_stride": MemoryLayout<ObjectQuad>.stride, "surface_face_stride": MemoryLayout<SurfaceFace>.stride,
                "entity_preview_stride": MemoryLayout<EntityPreview>.stride,
                "preview_vertices": geometry.vertices.count, "preview_vertex_bytes": geometry.vertices.count * MemoryLayout<PreviewVertex>.stride,
                "terrain_gpu_bytes": terrain.byteCount, "preview_gpu_bytes": preview?.byteCount ?? 0,
            ])
            await renderer.finish()
            editing.retire()
            await products.finish()
        }
        try JSONSerialization.data(withJSONObject: ["pid": ProcessInfo.processInfo.processIdentifier, "cases": cases], options: [.sortedKeys]).write(
            to: URL(fileURLWithPath: "/tmp/structura-entity-light-cost.json"), options: .atomic)
        XCTAssertEqual(cases.count, 2)
    }
}
