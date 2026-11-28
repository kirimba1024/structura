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
            let label = Text(rateText).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            if compact { label.font(Appearance.note).foregroundStyle(Appearance.ink) } else { label.modifier(SceneReadoutAppearance()) }
        }.buttonStyle(.plain).frame(width: compact ? 48 : 80, height: Appearance.controlHeight).hoverHint(
            "Frame rate · FPS\n" + (profiles.first.map { mode($0) + ". " } ?? "")
                + "Shown / target FPS over up to five seconds in this mode. Flight, idle limits and background are measured separately. Click for details."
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

    var details: some View {
        VStack(spacing: 0) {
            HStack(spacing: Appearance.grid) {
                ActionLabel("Performance", symbol: CommandIcon.performance.symbol).font(Appearance.note)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconActionButton(
                    CommandIcon.copy.symbol, title: "Copy performance report",
                    detail: "Copy the current measurements and workspace context."
                ) { session.copyPerformanceReport() }
                IconActionButton("xmark", title: "Close performance details", detail: "Return to the workspace.") { shown = false }
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: 480) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Up to 5 s per mode").font(Appearance.note)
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
                        Text(mode(profile)).font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                        row("Presented FPS", profile.fps.map { String(format: "%.1f", $0) } ?? "Waiting for display")
                        row("Measured display", "\(profile.presentationSamples) frames · " + String(format: "%.2f s", profile.presentationSeconds))
                        row("Frame interval · p95", milliseconds(profile.frameP95))
                        row("Display scheduling lead · p95", milliseconds(profile.displayLeadP95))
                        row("Shown after target · p95", milliseconds(profile.presentationLatenessP95))
                        row("Frame requests · p95 / max", milliseconds(profile.requestP95) + " / " + milliseconds(profile.requestMax))
                        row("CPU deadline misses · 5 s", "\(profile.deadlineMisses)")
                        row("CPU frame work · p95", milliseconds(profile.cpuP95))
                        row("Encoding CPU · p95", milliseconds(profile.encodingCPUP95))
                        row("Transparency sort CPU · p95", milliseconds(profile.transparencySortCPUP95))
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
                        if profiles.count > 1 {
                            Divider()
                            Text("Other recent modes").font(Appearance.note)
                            ForEach(Array(profiles.dropFirst().enumerated()), id: \.offset) { _, other in
                                row(mode(other), other.fps.map { String(format: "%.1f FPS", $0) } ?? "Waiting")
                            }
                        }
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
                        "Each mode has its own FPS and timings. Idle and background can be capped at 30 FPS. Scheduling lead is planned time before display; shown after target measures lateness. Encoding CPU is processor time; queue wait is separate. GPU covers the whole frame."
                    )
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }.padding(Appearance.panelPadding)
            }
        }.frame(width: 376).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit()
        }.font(Appearance.note)
    }
    private func milliseconds(_ value: Double?) -> String { value.map { String(format: "%.2f ms", $0) } ?? "—" }
    private var rateText: String {
        guard let profile = profiles.first else { return "— FPS" }
        let shown = profile.fps.map { String(format: "%.0f", $0) } ?? "—"
        let target = profile.context.targetFPS.map { String(format: "/%.0f", $0) } ?? ""
        return shown + target + (compact ? "" : " FPS")
    }
    private func mode(_ profile: RuntimeProfile) -> String {
        let context = profile.context
        let target = context.targetFPS.map { String(format: " · %.0f FPS target", $0) } ?? ""
        return (context.presentation ?? "Offscreen") + " · " + (context.activity ?? context.scene ?? "Scene") + target
    }
}
