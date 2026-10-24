import PixelUI
import Meshing
import SwiftUI

struct LoadingStatusBar: View {
    @Bindable var session: DocumentSession
    @State private var detailsShown = false

    var body: some View {
        TimelineView(.periodic(from: .now,by: 0.2)) { _ in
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
            HStack(spacing: 4) {
                Button { detailsShown.toggle() } label: {
                    if active {
                        VStack(spacing: 3) {
                            HStack(spacing: 4) {
                                Text(title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if let fraction = progress?.step.fraction { Text("\(Int(min(1,max(0,fraction))*100))%").monospacedDigit() }
                                else { ProgressView().controlSize(.mini).frame(width: 12,height: 12) }
                            }.font(.system(size: 11,weight: .bold,design: .monospaced))
                            SceneProgressBar(value: progress?.step.fraction)
                        }.frame(width: 152,height: 28)
                    } else if terrainFailed {
                        Text("\(session.terrainErrors.formatted()) unavailable").font(.system(size: 11,weight: .bold,design: .monospaced)).foregroundStyle(.red).lineLimit(1).frame(width: 100,height: 28)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: failed ? "exclamationmark.triangle" : session.editing?.hasUnsavedChanges == true ? "circle.fill" : "checkmark.circle")
                            Text(failed ? "Needs attention" : session.editing?.hasUnsavedChanges == true ? "Unsaved changes" : "Saved").lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }.foregroundStyle(.white).frame(width: 152,height: 28)
                    }
                }.buttonStyle(.plain).hoverHint("Loading and document status\n"+(active ? title : session.openingFailure?.message ?? saveNotice ?? (session.editing?.hasUnsavedChanges == true ? "Accepted edits are in memory. Save writes them to the document." : session.status))+" Click for progress, elapsed time and details.")
                    .accessibilityLabel("Document and loading details")
                    .hintPopover(isPresented: $detailsShown,arrowEdge: .bottom) {
                        ScrollView {
                        VStack(alignment: .leading,spacing: 8) {
                            Text(saving ? "Saving" : opening.status).font(Appearance.body)
                            if let saveNotice { Text(saveNotice).font(Appearance.note).textSelection(.enabled) }
                            if let message = session.editing?.statusModel.fileMessage,!message.isEmpty,message != saveNotice { Text(message).font(Appearance.note).textSelection(.enabled) }
                            Text(session.editing?.statusModel.message ?? "").font(Appearance.note)
                            Text(opening.details).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                            if let progress {
                                Text(progress.step.title).font(Appearance.note)
                                if let total = progress.step.total { Text("\(progress.step.completed) / \(total)").font(Appearance.note) }
                                Text("Elapsed "+OperationTime.format(progress.elapsed(at: now))).font(Appearance.note)
                                ForEach(Array(progress.stages.enumerated()),id: \.offset) { _,stage in
                                    HStack { Text(stage.title); Spacer(); Text(OperationTime.format(stage.seconds)) }.font(Appearance.note)
                                }
                            }
                            HStack {
                                IconActionButton("xmark",title:"Cancel opening",detail:"Cancel the current document opening. The previous document remains available.") { opening.cancelOpening() }.disabled(opening.openingStage == nil)
                                IconActionButton("arrow.clockwise",title:"Retry terrain",detail:"Retry reading unavailable terrain columns. Accepted document edits stay unchanged.") { Task { await session.coordinator?.retry() } }.disabled(session.terrainErrors == 0)
                            }
                        }.padding(12)
                        }.frame(width: 344,height: 360).foregroundStyle(Appearance.ink).background(Appearance.paper)
                    }
                if !active,terrainFailed {
                    IconActionButton("arrow.clockwise",title:"Retry unavailable terrain",detail:"Retry loading terrain that failed. Accepted document edits stay unchanged. Check Issues if the same source cannot be read.") { Task { await session.coordinator?.retry() } }
                }
            }.frame(width: 152,alignment: .trailing)
        }.frame(width: 152,height: Appearance.controlHeight).modifier(SceneReadoutAppearance())

    }

}

struct SceneProgressBar: View {
    let value: Double?
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.25))
                if let value { Rectangle().fill(.white).frame(width: geometry.size.width*min(1,max(0,value))) }
            }
        }.frame(height: 7).accessibilityLabel("Loading progress")
            .accessibilityValue(value.map { "\(Int(min(1,max(0,$0))*100)) percent" } ?? "In progress")
    }
}

struct LoadingProgressCell: View {
    let title: String
    let value: Double?
    var active = false
    var elapsed = ""
    var remaining: String?
    var visible = true

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).truncationMode(.middle).textRenderer(PixelTextRenderer()).layoutPriority(1)
            Spacer(minLength: 4)
            if visible,active,value == nil { ProgressView().controlSize(.mini).frame(width: 12) }
            Text(visible ? value.map { "\(Int(min(1,max(0,$0))*100))%" } ?? (active ? "Working" : "") : "")
                .font(Appearance.note).monospacedDigit().fixedSize().frame(width: 56)
            if visible {
                VStack(alignment: .leading,spacing: 0) {
                    Text("Elapsed \(elapsed.isEmpty ? "—" : elapsed)")
                    Text("Left \(remaining.map { "~"+$0 } ?? "—")")
                }.font(.system(size: 11,weight: .bold,design: .monospaced)).monospacedDigit().lineLimit(1).frame(width: 104,alignment: .leading)
            }
        }.padding(.horizontal,8).frame(maxWidth: .infinity).frame(height: Appearance.controlHeight)
            .background { PixelProgressBar(value: value).opacity(visible ? 1 : 0) }
    }
}

struct PixelProgressBar: View {
    let value: Double?
    var height: CGFloat = Appearance.controlHeight
    var body: some View {
        Canvas { context,size in
            context.fill(Path(CGRect(origin: .zero,size: size)),with: .color(Appearance.pressed.opacity(0.5)))
            guard let value else { return }
            let fill = CGRect(x: 0,y: 0,width: size.width*min(1,max(0,value)),height: size.height)
            context.fill(Path(fill),with: .color(Appearance.accent.opacity(0.28)))
        }.frame(height: height).border(Appearance.muted,width: 1).accessibilityLabel("Loading progress")
            .accessibilityValue(value.map { "\(Int($0*100)) percent" } ?? "In progress")
    }
}

enum OperationTime {
    static func format(_ seconds: Double,roundUp: Bool = false) -> String {
        guard seconds.isFinite else { return "—" }
        let value = Int(min(Double(Int.max/2),max(0,roundUp ? seconds.rounded(.up) : seconds.rounded(.down))))
        if value >= 3600 { return "\(value/3600)h \((value%3600)/60)m \(value%60)s" }
        if value >= 60 { return "\(value/60)m \(value%60)s" }
        return "\(value)s"
    }
}
