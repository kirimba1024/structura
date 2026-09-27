import AppKit
import SwiftUI
import Metal
import QuartzCore

@MainActor final class EditorSession: ObservableObject {
    @Published var title = "Structura"
    @Published var status = "Open a Java world to begin"
    @Published var details = ""
    @Published var coordinates = ""
    @Published var progress = 0.0
    @Published var lookMode = false
    var camera = FlightCamera()
    private(set) var renderer: MetalRenderer?
    private(set) var coordinator: TerrainCoordinator?
    let device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    let options: LaunchOptions
    private let cache: TerrainCache?
    private let setup = WorkPool(name: "World setup",count: 1)
    private var generation = 0
    private var opening: Task<Void,Never>?
    private var startCamera = FlightCamera()
    private var openedAt = 0.0
    private var captured = false
    private var finishing = false
    private var lastHUD = 0.0

    init(options: LaunchOptions) {
        self.options = options
        cache = options.cacheDirectory.map { TerrainCache(directory: $0) }
    }

    func open(_ world: URL) {
        opening?.cancel()
        generation += 1
        let ticket = generation, previous = coordinator
        renderer = nil; coordinator = nil
        status = "Reading world and textures…"; details = ""; progress = 0
        openedAt = CACurrentMediaTime(); captured = false; finishing = false
        releaseInput()
        let assets = options.assetURL(), device = device, radius = options.radius, timestamp = openedAt
        if options.smoke {
            Task {
                try? await Task.sleep(for: .seconds(options.duration))
                guard ticket == generation, !finishing else { return }
                await finishSmoke(error: nil)
            }
        }
        opening = Task { [self] in
            await previous?.stop()
            do {
                guard let device else { throw WorldError.invalid("Metal is unavailable on this Mac") }
                let (location,materials) = try await setup.run {
                    (try AnvilReader(world: world).location(), try MaterialLibrary.load(from: assets))
                }
                guard ticket == generation else { return }
                let renderer = try await setup.run { try MetalRenderer(device: device,materials: materials,openedAt: timestamp) }
                guard ticket == generation else { return }
                camera.position = location.position; camera.yaw = location.yaw; camera.pitch = location.pitch
                if options.smoke { camera.position.y += 48; camera.pitch = 40 }
                startCamera = camera
                title = location.name + " — Structura"
                self.renderer = renderer
                let coordinator = TerrainCoordinator(world: world,materials: materials,renderer: renderer,radius: radius,cache: cache) { [weak self] update in
                    guard let self, self.generation == ticket else { return }
                    self.show(update)
                }
                self.coordinator = coordinator
                status = "Loading nearby terrain…"
                await coordinator.update(position: camera.position)
            } catch {
                guard ticket == generation else { return }
                status = "Unable to open world"; details = error.localizedDescription
                if options.smoke { Task { await finishSmoke(error: error.localizedDescription) } }
            }
        }
    }

    func releaseInput() {
        camera.keys.removeAll(); camera.looking = false; camera.inputAt = nil; lookMode = false
    }

    func chooseWorld() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = "Choose a Java world folder containing level.dat and region."
        panel.begin { [weak self] response in if response == .OK, let url = panel.url { self?.open(url) } }
    }

    func show(_ update: StreamingStatus) {
        progress = Double(update.loaded+update.missing)/Double(max(1,update.requested))
        status = "\(update.loaded) / \(update.requested) columns · \(update.readCount) reads · \(update.reuseCount) reused"
        details = update.errors.isEmpty ? "Read-only · Detailed radius \(options.radius) blocks · \(update.approximateTypes) model limitations" : update.errors.joined(separator: "\n")
    }

    func tick(at time: Double, delta: Double, fast: Bool) {
        if options.smoke && renderer != nil {
            let elapsed = time-openedAt
            camera.keys = elapsed > 4 && elapsed < 7 ? [2] : []
            if elapsed > 8 && elapsed < 9 { camera.turn(dx: delta*160,dy: 0,time: time) }
            if elapsed > options.duration*0.65 && !captured, let path = options.screenshot {
                captured = true; Task { await renderer?.capture(to: path) }
            }
        }
        let moved = camera.advance(seconds: delta,time: time,fast: fast)
        if moved, let coordinator { let position = camera.position; Task { await coordinator.update(position: position) } }
        if time-lastHUD > 0.2 {
            lastHUD = time; coordinates = String(format: "X %.1f   Y %.1f   Z %.1f   ·   %.0f blocks/s",camera.position.x,camera.position.y,camera.position.z,camera.speed)
        }
    }

    func shutdown() async {
        opening?.cancel()
        await opening?.value
        await coordinator?.finish()
        await renderer?.finish()
        await cache?.flush()
    }

    private func finishSmoke(error: String?) async {
        guard !finishing else { return }
        finishing = true
        await shutdown()
        var report: [String: Any] = [:], failures: [String] = []
        if let error { failures.append(error) }
        if let renderer {
            let data = await renderer.report()
            report = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        if let coordinator {
            let s = await coordinator.statistics()
            failures.append(contentsOf: s.errors)
            report["products"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(s.products))
            report["streaming"] = ["loaded":s.loaded,"requested":s.requested,"missing":s.missing,"active":s.active,"reads":s.readCount,"reuse":s.reuseCount,"mesh_task_wall_ms_sum":s.meshMilliseconds,"store_bytes":s.cpuBytes,"errors":s.errors,"simplified_block_types":s.approximateTypes,"simplified_block_states":s.approximateStates]
        }
        if let cache { report["terrain_cache"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(await cache.statistics())) }
        report["scope"] = "Native read-only viewer; JSON blocks and static object models; no LOD or editing tools"
        report["route"] = "spawn +48Y; strafe 64 blocks/s at 4–7s; turn at 8–9s"
        report["radius"] = options.radius; report["duration_seconds"] = options.duration
        report["initial_camera"] = ["position": [startCamera.position.x,startCamera.position.y,startCamera.position.z],"yaw": startCamera.yaw,"pitch": startCamera.pitch]
        report["final_camera"] = [camera.position.x,camera.position.y,camera.position.z]
        if (report["terrain_frames"] as? Int ?? 0) == 0 { failures.append("No terrain frame was presented; keep the window visible and display awake") }
        if let failure = report["capture_or_gpu_error"] as? String { failures.append(failure) }
        report["fatal_error"] = failures.isEmpty ? NSNull() : failures.joined(separator: "\n") as Any
        do {
            let data = try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys])
            if let path = options.output { try data.write(to: path,options: .atomic) }
            else { FileHandle.standardOutput.write(data) }
        } catch {
            failures.append(error.localizedDescription)
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
        }
        exit(failures.isEmpty ? 0 : 1)
    }
}
