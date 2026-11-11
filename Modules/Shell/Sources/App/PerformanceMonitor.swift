import Concurrency
import Diagnostics
import PixelUI
import Streaming
import SwiftUI

struct PerformanceMonitor: View {
    let session: DocumentSession
    var compact = false
    @State private var shown = false
    @State private var profiles: [RuntimeProfile] = []
    @State private var memory: ProcessMemory?
    @State private var terrain: StreamingStatus?
    @State private var execution: WorkReport?
    @State private var geometryBytes = 0

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            let label = Text(profiles.first?.fps.map { String(format: "%.0f FPS", $0) } ?? "— FPS").monospacedDigit()
            if compact { label.font(Appearance.note).foregroundStyle(Appearance.ink) } else { label.modifier(SceneReadoutAppearance()) }
        }.buttonStyle(.plain).frame(width: compact ? 48 : 80, height: Appearance.controlHeight).hoverHint(
            "Frame rate · FPS\nFrames shown per second over the last five seconds. Click to inspect CPU and GPU time, memory, queues and the performance report."
        )
        .hintPopover(isPresented: $shown, arrowEdge: .bottom) { details }
        .task {
            while !Task.isCancelled {
                if let renderer = session.renderer {
                    let next = await renderer.liveMetrics()
                    let bytes = await renderer.bytes
                    let usage = await Task.detached(priority: .utility) { ProcessMemory.read() }.value
                    let statistics = await session.coordinator?.statistics()
                    guard !Task.isCancelled else { return }
                    guard session.renderer === renderer else { continue }
                    profiles = next
                    memory = usage
                    geometryBytes = bytes
                    terrain = statistics
                    session.missingLightColumns = next.first?.missingLightColumns ?? 0
                    execution = WorkScheduler.shared.report()
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Performance")
                    Spacer()
                    Text("5 s window").font(Appearance.note)
                }
                if !MetalRuntimeDiagnostics.active.isEmpty {
                    Text(
                        "Metal diagnostics: " + MetalRuntimeDiagnostics.active.joined(separator: ", ")
                            + ". Use the Structura Release scheme for normal performance."
                    )
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                if let profile = profiles.first {
                    HStack {
                        Text((profile.context.scene ?? "Scene") + " · " + profile.context.lighting)
                        Spacer()
                        Text("\(profile.context.width) × \(profile.context.height)")
                    }.font(Appearance.note)
                    row("Presented FPS", profile.fps.map { String(format: "%.1f", $0) } ?? "Waiting for display")
                    row("Frame interval · p95", milliseconds(profile.frameP95))
                    row("Frame requests · p95 / max", milliseconds(profile.requestP95) + " / " + milliseconds(profile.requestMax))
                    row("CPU deadline misses · 5 s", "\(profile.deadlineMisses)")
                    row("CPU frame work · p95", milliseconds(profile.cpuP95))
                    row("Encoding CPU · p95", milliseconds(profile.encodingCPUP95))
                    row("GPU frame · p95", milliseconds(profile.gpuP95))
                    row("Render queue wait · p95", milliseconds(profile.stages[FrameStage.queue.rawValue]))
                    Divider()
                    ForEach(FrameStage.allCases.filter { $0 != .queue }, id: \.self) { stage in
                        row(stage.rawValue.capitalized, milliseconds(profile.stages[stage.rawValue]))
                    }
                    row("Visible columns / draw calls", "\(profile.visibleColumns) / \(profile.drawCalls)")
                    row("Quads / cloud cells", "\(profile.quads.formatted()) / \(profile.cloudCells.formatted())")
                    row("Effect emitters / particles", "\(profile.effectEmitters) / \(profile.effectEmitters*64)")
                    row("Skipped / GPU busy · total", "\(profile.missedRequests) / \(profile.busyGPU)")
                } else {
                    Text("Move through the scene to collect frames.").font(Appearance.note)
                }
                Divider()
                if let memory { row("Process footprint", ByteCountFormatter.string(fromByteCount: Int64(memory.footprintBytes), countStyle: .memory)) }
                row("GPU geometry", ByteCountFormatter.string(fromByteCount: Int64(geometryBytes), countStyle: .memory))
                if let terrain {
                    row("Terrain loaded / active", "\(terrain.loaded) / \(terrain.active)")
                    row("Reads / reused", "\(terrain.readCount) / \(terrain.reuseCount)")
                }
                if let execution { row("Work running / queued", "\(execution.running) / \(execution.waiting)") }
                Text(
                    "Frame and stage rows show elapsed time. Encoding CPU shows processor time on the render thread, helping distinguish computation from waiting. Queue wait is separate. GPU covers the whole frame; the report includes maps, caches, input latency and camera position."
                )
                .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                IconActionButton(
                    "doc.on.doc", title: "Copy performance report",
                    detail: "Copy the current performance measurements and workspace context. This does not change the document."
                ) { session.copyPerformanceReport() }
            }.padding(12)
        }.frame(width: 376, height: 540).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit()
        }.font(Appearance.note)
    }
    private func milliseconds(_ value: Double?) -> String { value.map { String(format: "%.2f ms", $0) } ?? "—" }
}
