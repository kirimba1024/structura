import SwiftUI

struct LoadingStatusBar: View {
    @Bindable var session: EditorSession
    @State private var detailsShown = false

    var body: some View {
        TimelineView(.periodic(from: .now,by: 0.2)) { _ in
            let savingProgress = session.editing?.statusModel.saveProgress?.snapshot
            let saving = savingProgress?.outcome == nil && savingProgress != nil
            let terrain = session.terrainLoading?.snapshot
            let progress = saving ? savingProgress : session.openingStage != nil ? session.loading?.snapshot : terrain
            let active = saving || session.openingStage != nil || terrain?.outcome == nil && terrain != nil
            let now = ProcessInfo.processInfo.systemUptime
            VStack(alignment: .leading,spacing: 0) {
                HStack(spacing: 4) {
                    LoadingProgressCell(
                        title: saving ? "Saving · \(progress?.step.title ?? "Preparing")" : session.openingStage == nil ? session.status : "Opening · \(progress?.step.title ?? "Preparing")",
                        value: session.openingStage != nil || saving ? progress?.step.fraction : session.progress,
                        active: active,
                        elapsed: active ? progress.map { OperationTime.format($0.elapsed(at: now)) } ?? "" : "",
                        remaining: active ? progress?.remaining.map { OperationTime.format($0,roundUp: true) } : nil,
                        visible: active)
                        .help(session.openingName.isEmpty ? session.details : session.openingName)
                    Button("Cancel") { session.cancelOpening() }.disabled(session.openingStage == nil).frame(width: 76)
                    Button("Retry") { Task { await session.coordinator?.retry() } }.disabled(session.terrainErrors == 0).frame(width: 68)
                    IssuesButton(log: session.issues) { session.sheet = .issues }
                    Button { detailsShown.toggle() } label: { Image(systemName: detailsShown ? "chevron.down" : "chevron.up") }
                        .frame(width: 28).help("Show loading stages and timings")
                }.frame(height: Appearance.controlHeight)
                if detailsShown {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            if let progress {
                                if let total = progress.step.total { Text("\(progress.step.completed) / \(total)") }
                                if progress.outcome == nil { Text("\(progress.step.title) \(OperationTime.format(progress.stageElapsed(at: now)))") }
                                ForEach(Array(progress.stages.enumerated()),id: \.offset) { _,stage in Text("\(stage.title) \(OperationTime.format(stage.seconds))") }
                            }
                            Text(session.details)
                        }.font(Appearance.note).monospacedDigit().fixedSize()
                    }.scrollIndicators(.hidden).frame(height: 24)
                }
            }.padding(.horizontal,4).padding(.vertical,2)
        }.frame(height: Appearance.statusHeight+(detailsShown ? 24 : 0)).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }

}

struct LoadingProgressCell: View {
    let title: String
    let value: Double?
    var active = false
    var clock: Double?
    var elapsed = ""
    var remaining: String?
    var visible = true

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).truncationMode(.middle).textRenderer(PixelTextRenderer()).layoutPriority(1)
            Spacer(minLength: 4)
            Text(visible ? value.map { "\(Int(min(1,max(0,$0))*100))%" } ?? "" : "")
                .font(Appearance.note).monospacedDigit().fixedSize().frame(width: 40)
            if visible {
                VStack(alignment: .leading,spacing: 0) {
                    Text("Elapsed \(elapsed.isEmpty ? "—" : elapsed)")
                    Text("Left \(remaining.map { "~"+$0 } ?? "—")")
                }.font(.system(size: 10)).monospacedDigit().lineLimit(1).frame(width: 104,alignment: .leading)
            }
        }.padding(.horizontal,8).frame(maxWidth: .infinity).frame(height: Appearance.controlHeight)
            .background { PixelProgressBar(value: value,active: active,clock: clock).opacity(visible ? 1 : 0) }
    }
}

struct PixelProgressBar: View {
    let value: Double?
    var active = false
    var clock: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0/30,paused: !active || value != nil || reduceMotion || clock != nil)) { timeline in
            Canvas { context,size in
                context.fill(Path(CGRect(origin: .zero,size: size)),with: .color(Appearance.pressed.opacity(0.5)))
                let fill: CGRect
                if let value {
                    fill = CGRect(x: 0,y: 0,width: size.width*min(1,max(0,value)),height: size.height)
                } else if active {
                    let time = clock ?? timeline.date.timeIntervalSinceReferenceDate
                    let position = reduceMotion ? 0.5 : (1-cos(time * .pi/1.2))/2
                    let width = size.width/3
                    fill = CGRect(x: (size.width-width)*position,y: 0,width: width,height: size.height)
                } else { return }
                context.fill(Path(fill),with: .color(Appearance.accent.opacity(0.28)))
            }
        }.frame(height: Appearance.controlHeight).border(Appearance.muted,width: 1).accessibilityLabel("Loading progress")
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
