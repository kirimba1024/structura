import Concurrency
import Meshing
import PixelUI
import SwiftUI

struct LoadingStatusBar: View {
    @Bindable var session: DocumentSession
    var compact = false
    @State private var detailsShown = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let opening = session.workshop.opening ?? session
            let savingProgress = session.editing?.statusModel.saveProgress?.snapshot
            let saving = savingProgress?.outcome == nil && savingProgress != nil
            let terrain = session.editing?.isolation == nil ? session.terrainLoading?.snapshot : nil
            let isolating = session.editing?.isolationWork.running == true
            let progress = saving ? savingProgress : opening.openingStage != nil ? opening.loading?.snapshot : isolating ? nil : terrain
            let active = saving || opening.openingStage != nil || isolating || terrain?.outcome == nil && terrain != nil
            let terrainFailed = terrain?.outcome == .failed && session.terrainErrors > 0
            let saveNotice = session.editing?.saveNotice
            let failed = session.openingFailure != nil || saveNotice != nil || terrainFailed
            let title = isolating && !saving ? "Preparing Isolate" : progress?.step.title ?? "Working"
            let now = ProcessInfo.processInfo.systemUptime
            let status = failed ? "Needs attention" : session.editing?.hasUnsavedChanges == true ? "Unsaved changes" : "Saved"
            let fraction = progress?.step.fraction.map { "\(Int(min(1,max(0,$0))*100))%" }
            let width: CGFloat? = compact ? nil : 152
            HStack(spacing: 4) {
                Button {
                    detailsShown.toggle()
                } label: {
                    if active, compact {
                        ProgressView(value: progress?.step.fraction).progressViewStyle(.circular).controlSize(.small)
                            .frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                    } else if active {
                        VStack(spacing: 3) {
                            HStack(spacing: 4) {
                                Text(title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if let fraction = progress?.step.fraction {
                                    Text("\(Int(min(1,max(0,fraction))*100))%").monospacedDigit()
                                } else {
                                    ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                                }
                            }.font(.system(size: 11, weight: .bold, design: .monospaced))
                            SceneProgressBar(value: progress?.step.fraction)
                        }.frame(width: 152, height: 28)
                    } else if terrainFailed, !compact {
                        Text("\(session.terrainErrors.formatted()) unavailable").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(
                            .red
                        ).lineLimit(1).frame(width: 100, height: 28)
                    } else {
                        HStack(spacing: 6) {
                            ActionIcon(
                                failed ? "exclamationmark.triangle" : session.editing?.hasUnsavedChanges == true ? "circle.fill" : "checkmark.circle", size: 24
                            )
                            .frame(width: 28, height: 28).background(Appearance.paper).border(Appearance.muted)
                            if !compact {
                                Text(status).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                            }
                        }.foregroundStyle(.white).frame(width: width, height: 28)
                    }
                }.buttonStyle(.plain).hoverHint(
                    "Loading and document status\n"
                        + (active
                            ? title
                            : session.openingFailure?.message ?? saveNotice
                                ?? (session.editing?.hasUnsavedChanges == true
                                    ? "Accepted edits are in memory. Save writes them to the document." : session.status))
                        + " Click for progress, elapsed time and details."
                )
                .accessibilityLabel("Document and loading details")
                .accessibilityValue(active ? [title, fraction].compactMap { $0 }.joined(separator: " · ") : status)
                .hintPopover(isPresented: $detailsShown, arrowEdge: .bottom) {
                    LoadingDetailsPanel(
                        title: saving ? "Saving" : opening.status,
                        messages: [saveNotice, session.editing?.statusModel.fileMessage, session.editing?.statusModel.message, opening.details].compactMap {
                            $0
                        },
                        progress: progress, now: now, cancelOpening: opening.openingStage == nil ? nil : { opening.cancelOpening() },
                        reload: session.terrainErrors == 0 ? nil : { Task { await session.coordinator?.retry() } }, close: { detailsShown = false })
                }
                if !active, terrainFailed {
                    IconActionButton(
                        "arrow.clockwise", title: "Retry unavailable terrain",
                        detail: "Retry loading terrain that failed. Accepted document edits stay unchanged. Check Issues if the same source cannot be read."
                    ) { Task { await session.coordinator?.retry() } }
                }
            }.frame(width: width, alignment: .trailing)
        }.frame(width: compact ? nil : 152, height: Appearance.controlHeight).modifier(SceneReadoutAppearance())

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
                        headerButton("stop", title: "Cancel opening", detail: "Cancel this opening and keep the previous document.", action: cancelOpening)
                    }
                    headerButton(
                        "arrow.clockwise", title: "Reload unavailable terrain", detail: "Retry unavailable columns. Accepted document edits stay unchanged.",
                        action: reload)
                    headerButton("xmark", title: "Close loading details", detail: "Return to the scene. Loading and accepted changes continue.", action: close)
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
                Rectangle().fill(.white.opacity(0.25))
                if let value { Rectangle().fill(.white).frame(width: geometry.size.width * min(1, max(0, value))) }
            }
        }.frame(height: 7).accessibilityLabel("Loading progress")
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
