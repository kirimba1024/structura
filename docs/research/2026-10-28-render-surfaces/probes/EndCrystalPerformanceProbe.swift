import Assets
import Darwin
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class EndCrystalPerformanceProbe: XCTestCase {
    func testMeasureMeshingAndGPUWithoutChangingTheGeneralLeafPath() async throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_RENDER_PERFORMANCE"] else { throw XCTSkip("Explicit render performance probe") }
        let materials = try TestResources.java1211Materials(),models = try XCTUnwrap(materials.objects),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 640,height: 400,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor)),mesher = ObjectMesher(library: models,materials: materials)
        var scenarios: [[String:Any]] = []
        for (name,count,leaves,kind) in [("one-crystal",1,false,"end_crystal"),("512-crystals",512,false,"end_crystal"),
            ("128-pigs",128,false,"pig"),("4096-leaves",0,true,"")] {
            let column = try fixture(count: count,leaves: leaves,kind: kind)
            func build() throws -> TerrainPacket {
                try mesher.attach(to: TerrainMesher.build(column,neighbors: [:],materials: materials),column: column)
            }
            for _ in 0..<3 { _ = try build() }
            var wall: [Double] = [],cpu: [Double] = [],sum = 0
            for _ in 0..<30 {
                let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW),thread = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let packet = try build()
                cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-thread)/1_000_000)
                wall.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-started)/1_000_000)
                sum += packet.byteCount
            }
            let packet = try build(),renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
            _ = await renderer.retain([column.address],revision: 1)
            _ = try await renderer.install([packet],documentRevision: 0)
            let focus = SIMD3<Double>(8,leaves ? 8 : kind == "pig" ? 1.5 : count == 1 ? 8.4 : 7.5,8)
            let eye = focus+(count == 1 ? SIMD3<Double>(3,2,4) : SIMD3<Double>(23,17,27))
            let camera = CameraSnapshot(position: eye,forward: simd_normalize(SIMD3<Float>(focus-eye)),aspect: 1.6,inputAt: nil)
            var frame = DrawableFrame(texture: texture,camera: camera)
            frame.time = 0; frame.view.animatedTextures = false; frame.view.weatherMode = .clear; frame.view.clouds = false
            var gpu: [Double] = [],roundTrip: [Double] = []
            for index in 0..<80 {
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                let milliseconds = await withCheckedContinuation { (done: CheckedContinuation<Double,Never>) in
                    Task { await renderer.draw(frame) { time,error in XCTAssertNil(error); done.resume(returning: time) } }
                }
                if index >= 10 {
                    gpu.append(milliseconds)
                    roundTrip.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start)/1_000_000)
                }
            }
            let rendererReport = try JSONSerialization.jsonObject(with: await renderer.report())
            scenarios.append(["scenario":name,"entities":count,"meshing_wall_ms":wall,"meshing_cpu_ms":cpu,"gpu_ms":gpu,"frame_round_trip_ms":roundTrip,
                "opaque_quads":packet.opaque.count,"translucent_quads":packet.translucent.count,"object_quads":packet.objects.count,"geometry_bytes":packet.byteCount,
                "checksum":sum,"renderer":rendererReport])
            await renderer.finish()
        }
        let report: [String:Any] = ["pid":ProcessInfo.processInfo.processIdentifier,"environment":["os":ProcessInfo.processInfo.operatingSystemVersionString,
            "device":device.name,"thermal":ProcessInfo.processInfo.thermalState.rawValue,"processors":ProcessInfo.processInfo.processorCount],"scenarios":scenarios]
        try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: output))
        XCTAssertEqual(scenarios.count,4)
    }

    private func fixture(count: Int,leaves: Bool,kind: String) throws -> ChunkColumn {
        let entities = try (0..<count).map { index in
            let position = count == 1 ? SIMD3<Double>(8,8,8) : SIMD3<Double>(Double(index%8)*2+0.5,Double(index/64)*2,Double(index/8%8)*2+0.5)
            let data: NBT = .compound(["id":.string("minecraft:"+kind),"Pos":.list(type: 6,[.double(position.x),.double(position.y),.double(position.z)])])
            return try XCTUnwrap(WorldEntity.read(.list(type: 10,[data])).first)
        }
        let sections = leaves ? [0:SectionPage(y: 0,palette: [try BlockCatalog.resolve("minecraft:oak_leaves")],indices: [UInt16](repeating: 0,count: 4096))] : [:]
        return ChunkColumn(address: .init(x: 0,z: 0),dataVersion: 3955,sections: sections,sourceBytes: 0,fingerprint: 0,entities: entities)
    }
}
