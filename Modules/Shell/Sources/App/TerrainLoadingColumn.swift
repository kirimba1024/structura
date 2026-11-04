import PixelUI
import SwiftUI

struct TerrainLoadingColumn: View {
    static let width: CGFloat = 28
    static let barWidth: CGFloat = 8
    static let barHeight: CGFloat = 92
    @Bindable var session: DocumentSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailsShown = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let opening = session.workshop.opening ?? session
            let terrain = session.editing?.isolation == nil ? session.terrainLoading?.snapshot : nil
            let progress = opening.openingStage != nil ? opening.loading?.snapshot : terrain
            let finished = progress == nil || progress?.outcome != nil
            let fraction = finished ? 1 : min(1, max(0, progress?.step.fraction ?? 0))
            let failed = terrain?.outcome == .failed && session.terrainErrors > 0
            let percent = "\(Int((fraction * 100).rounded(.down)))%"
            let summary =
                failed
                ? "\(session.terrainErrors.formatted()) columns unavailable"
                : finished ? "Terrain ready" : "\(progress?.step.title ?? "Loading terrain") \(percent)"
            Button {
                detailsShown.toggle()
            } label: {
                VStack(spacing: 4) {
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(Color.white.opacity(0.22))
                        Rectangle().fill(Appearance.accent).frame(height: Self.barHeight * fraction)
                        if failed { Rectangle().fill(Color.red).frame(height: 3).frame(maxHeight: .infinity, alignment: .top) }
                    }
                    .frame(width: Self.barWidth, height: Self.barHeight)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: fraction)
                    Text(percent).font(.system(size: 10, weight: .bold, design: .monospaced)).monospacedDigit().lineLimit(1).fixedSize()
                        .foregroundStyle(failed ? Color.red : Color.white)
                        .shadow(color: .black, radius: 0, x: -1, y: -1).shadow(color: .black, radius: 0, x: 1, y: 1)
                        .shadow(color: .black, radius: 0, x: 1, y: -1).shadow(color: .black, radius: 0, x: -1, y: 1)
                }
                .frame(width: Self.width).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverHint("Terrain loading\n\(summary). Click for all loading details.")
            .accessibilityLabel("Terrain loading")
            .accessibilityValue(summary)
            .hintPopover(isPresented: $detailsShown, arrowEdge: .leading) {
                LoadingDetailsPanel(
                    title: finished ? summary : opening.status, messages: [opening.details].compactMap { $0 }, progress: progress,
                    now: ProcessInfo.processInfo.systemUptime, cancelOpening: opening.openingStage == nil ? nil : { opening.cancelOpening() },
                    reload: session.terrainErrors == 0 ? nil : { Task { await session.coordinator?.retry() } }, close: { detailsShown = false })
            }
        }
    }
}
