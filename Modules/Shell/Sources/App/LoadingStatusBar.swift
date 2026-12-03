import Concurrency
import Meshing
import PixelUI
import SwiftUI

@MainActor struct SceneLoadingState {
    let opening: DocumentSession
    let progress: LoadingProgress.Snapshot?
    let title: String
    let active: Bool
    let failed: Bool
    let canRetryTerrain: Bool
    let fraction: Double?
    let messages: [String]

    init(session: DocumentSession) {
        opening = session.openingOverWorkspace ?? session.workshop.opening ?? session
        let isolating = session.editing?.isolationWork.running == true
        let terrain = session.editing?.isolation == nil && !session.isLocalWorkspace ? session.terrainLoading?.snapshot : nil
        let terrainFailed = terrain?.outcome == .failed && session.terrainErrors > 0
        let terrainActive = terrain != nil && terrain?.outcome == nil
        let resourceUpdate = session.application.resourceUpdate
        var messages: [String] = []
        var sceneReady = false
        if let stage = opening.openingStage, opening.openingFailure == nil {
            progress = opening.loading?.snapshot
            title = progress?.step.title ?? stage
            active = true
            failed = false
        } else if case .loading(let loading) = resourceUpdate {
            let snapshot = loading.snapshot
            progress = snapshot
            title = snapshot.step.title
            active = true
            failed = false
        } else if isolating {
            progress = nil
            title = "Preparing Isolate"
            active = true
            failed = false
        } else if let failure = opening.openingFailure {
            progress = opening.loading?.snapshot
            title = "Loading failed"
            messages = [failure.message, failure.details]
            active = opening.openingStage != nil
            failed = true
        } else if case .finished(let loading, .some(let error)) = resourceUpdate {
            progress = loading.snapshot
            title = "Resource update failed"
            messages = [error]
            active = false
            failed = true
        } else if terrainActive || terrainFailed {
            progress = terrain
            title = terrainFailed ? "Terrain incomplete" : "Loading terrain"
            messages = [session.terrainDetails]
            active = terrainActive
            failed = terrainFailed
        } else if case .finished(let loading, nil) = resourceUpdate {
            progress = loading.snapshot
            title = "Resources ready"
            active = false
            failed = false
        } else {
            progress = terrain
            sceneReady = terrain == nil && (session.isLocalWorkspace || session.editing?.structure != nil)
            title =
                if terrain?.outcome == .cancelled { "Loading cancelled" } else if terrain != nil {
                    "Terrain ready"
                } else { sceneReady ? "Scene ready" : "Waiting for terrain" }
            messages = terrain == nil ? [] : [session.terrainDetails]
            active = false
            failed = false
        }
        canRetryTerrain = terrainFailed && !active
        fraction = progress?.outcome == .completed ? 1 : progress?.step.fraction ?? (sceneReady ? 1 : nil)
        self.messages = messages.reduce(into: []) {
            if !$1.isEmpty, !$0.contains($1) { $0.append($1) }
        }
    }
}

struct LoadingStatusBar: View {
    static let width: CGFloat = 152
    @Bindable var session: DocumentSession
    @State private var detailsShown = false

    var body: some View {
        let state = SceneLoadingState(session: session)
        TimelineView(.animation(minimumInterval: 0.2, paused: !state.active)) { _ in
            let state = SceneLoadingState(session: session)
            let opening = state.opening
            let retry = state.canRetryTerrain
            HStack(spacing: 4) {
                Button {
                    detailsShown.toggle()
                } label: {
                    VStack(spacing: 3) {
                        HStack(spacing: 4) {
                            Text(state.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if let fraction = state.fraction {
                                Text("\(Int(min(1, max(0, fraction)) * 100))%").monospacedDigit()
                            } else if state.active {
                                ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                            }
                        }.font(Appearance.note.monospacedDigit())
                        SceneProgressBar(value: state.fraction)
                    }.frame(width: retry ? Self.width - 32 : Self.width, height: 28)
                        .foregroundStyle(state.failed ? Color.red : Appearance.ink)
                }.buttonStyle(.plain)
                    .hoverHint("Scene loading\n" + ([state.title] + state.messages).joined(separator: "\n") + " Click for progress, elapsed time and details.")
                    .accessibilityLabel("Scene loading details")
                    .accessibilityValue(state.title + (state.fraction.map { " · \(Int(min(1, max(0, $0)) * 100))%" } ?? ""))
                    .hintPopover(isPresented: $detailsShown, arrowEdge: .bottom) {
                        LoadingDetailsPanel(
                            title: state.title, messages: state.messages, progress: state.progress, now: ProcessInfo.processInfo.systemUptime,
                            cancelOpening: opening.openingStage == nil ? nil : { opening.cancelOpening() },
                            reload: retry ? { Task { await session.coordinator?.retry() } } : nil, close: { detailsShown = false })
                    }
                if retry {
                    IconActionButton(
                        CommandIcon.refresh.symbol, title: "Retry unavailable terrain",
                        detail: "Retry loading terrain that failed. Accepted document edits stay unchanged. Check Issues if the same source cannot be read."
                    ) { Task { await session.coordinator?.retry() } }
                }
            }.frame(width: Self.width, alignment: .trailing)
        }.frame(width: Self.width, height: Appearance.controlHeight).font(Appearance.note).foregroundStyle(Appearance.ink)
    }
}

struct LoadingDetailsPanel: View {
    let title: String
    let messages: [String]
    let progress: LoadingProgress.Snapshot?
    let now: Double
    var cancelOpening: (() -> Void)? = nil
    var reload: (() -> Void)? = nil
    let close: () -> Void

    private var uniqueMessages: [String] {
        messages.reduce(into: []) { result, message in
            if !message.isEmpty, message != title, !result.contains(message) { result.append(message) }
        }
    }

    var body: some View {
        ContentSizedScrollView(maximumHeight: 360) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text(title).font(Appearance.body).lineLimit(2)
                    Spacer(minLength: 4)
                    if let cancelOpening {
                        headerButton(
                            CommandIcon.stop.symbol, title: "Cancel opening", detail: "Cancel this opening and keep the previous document.",
                            action: cancelOpening)
                    }
                    headerButton(
                        CommandIcon.refresh.symbol, title: "Reload unavailable terrain",
                        detail: "Retry unavailable columns. Accepted document edits stay unchanged.",
                        action: reload)
                    headerButton(
                        CommandIcon.cancel.symbol, title: "Close loading details", detail: "Return to the scene. Loading and accepted changes continue.",
                        action: close)
                }
                ForEach(uniqueMessages, id: \.self) { message in
                    Text(message).font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if let progress {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        if progress.outcome == nil, progress.step.title != title { metric("Stage", progress.step.title) }
                        if let total = progress.step.total { metric("Completed", "\(progress.step.completed.formatted()) / \(total.formatted())") }
                        metric("Elapsed", OperationTime.format(progress.elapsed(at: now)))
                        if progress.stages.count > 1 {
                            ForEach(Array(progress.stages.enumerated()), id: \.offset) { _, stage in metric(stage.title, OperationTime.format(stage.seconds)) }
                        }
                    }.font(Appearance.note)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 344).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Appearance.secondaryInk)
            Text(value).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headerButton(_ symbol: String, title: String, detail: String, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            ActionIcon(symbol, size: 16).frame(width: 28, height: 28)
        }
        .buttonStyle(.plain).disabled(action == nil).accessibilityLabel(title).hoverHint(title + "\n" + detail)
    }
}

struct SceneProgressBar: View {
    let value: Double?
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Appearance.muted.opacity(0.3))
                if let value { Rectangle().fill(Appearance.accent).frame(width: geometry.size.width * min(1, max(0, value))) }
            }
        }.frame(height: 3).accessibilityLabel("Loading progress")
            .accessibilityValue(value.map { "\(Int(min(1,max(0,$0))*100)) percent" } ?? "In progress")
    }
}

struct PixelProgressBar: View {
    let value: Double?
    var height: CGFloat = Appearance.controlHeight
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Appearance.pressed.opacity(0.5)))
            guard let value else { return }
            let fill = CGRect(x: 0, y: 0, width: size.width * min(1, max(0, value)), height: size.height)
            context.fill(Path(fill), with: .color(Appearance.accent.opacity(0.28)))
        }.frame(height: height).border(Appearance.muted, width: 1).accessibilityLabel("Loading progress")
            .accessibilityValue(value.map { "\(Int($0*100)) percent" } ?? "In progress")
    }
}

enum OperationTime {
    static func format(_ seconds: Double, roundUp: Bool = false) -> String {
        guard seconds.isFinite else { return "—" }
        let value = Int(min(Double(Int.max / 2), max(0, roundUp ? seconds.rounded(.up) : seconds.rounded(.down))))
        if value >= 3600 { return "\(value/3600)h \((value%3600)/60)m \(value%60)s" }
        if value >= 60 { return "\(value/60)m \(value%60)s" }
        return "\(value)s"
    }
}
