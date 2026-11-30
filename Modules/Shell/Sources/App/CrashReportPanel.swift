import AppKit
import Concurrency
import DataUI
import Diagnostics
import Editing
import FileIO
import Formats
import MapsCore
import Meshing
import Observation
import PixelUI
import SwiftUI
import UniformTypeIdentifiers
import Voxel
import WorldModel

@Observable @MainActor final class CrashReportReview {
    private static let initialStatus = "Paste a crash report or open a text file."
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            stop()
            clearLocations()
            status = text.isEmpty ? Self.initialStatus : "Choose Find locations to read the current text."
        }
    }
    private(set) var hints: [CrashReportHint] = []
    private(set) var status = CrashReportReview.initialStatus
    var useCurrentDimension = false
    private(set) var running = false
    @ObservationIgnored private var work = LatestTask()
    private static let sharedWorker = WorkPool(name: "Crash report", count: 1, priority: .maintenance)
    private let worker: WorkPool

    private(set) var inspectedHint: Int?
    private(set) var returnContext: UUID?

    init(worker: WorkPool? = nil) { self.worker = worker ?? Self.sharedWorker }

    func reset() {
        stop()
        text = ""
        clearLocations()
        status = Self.initialStatus
    }
    func wait() async { await work.wait() }

    func available(_ hint: CrashReportHint, in session: DocumentSession) -> Bool {
        guard !running, hints.indices.contains(hint.id), hints[hint.id] == hint else { return false }
        return hint.dimension.map { $0 == session.dimensionID } ?? useCurrentDimension
    }

    private func clearLocations() {
        hints = []
        useCurrentDimension = false
        inspectedHint = nil
        returnContext = nil
    }

    func stop() {
        work.cancel()
        running = false
    }

    func parse(in session: DocumentSession) {
        let source = text
        guard !source.isEmpty else { return }
        running = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { running = false } }
            do {
                let result = try await worker.runCancellable { check in try CrashReportHints.parse(source, check: check) }
                guard work.accepts(ticket), text == source else { return }
                hints = result
                status =
                    result.isEmpty
                    ? "No supported coordinate fields found. Copy explicit locations into Find objects or Go to."
                    : "\(result.count) explicit locations · current dimension: \(session.dimensionID)"
            } catch is CancellationError {} catch {
                if work.accepts(ticket), text == source { status = error.localizedDescription }
            }
        }
    }

    func open(in session: DocumentSession, editing: EditingSession) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .text]
        running = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { running = false } }
            guard let file = await session.chooseFile(panel), work.accepts(ticket), session.editing === editing else { return }
            do {
                let source = try await worker.runCancellable { check in
                    let bytes = try BoundedFile.read(file, limit: CrashReportHints.byteLimit, reason: "Crash report files support up to 1 MiB", check: check)
                    try check()
                    guard let text = String(data: bytes, encoding: .utf8) else { throw WorldError.invalid("Crash report must be UTF-8 text") }
                    return text
                }
                guard work.accepts(ticket), session.editing === editing else { return }
                if text == source { clearLocations() } else { text = source }
                status = "Report loaded. Choose Find locations to extract its coordinates."
            } catch is CancellationError {} catch {
                if work.accepts(ticket), session.editing === editing { status = error.localizedDescription }
            }
        }
    }

    func goTo(_ hint: CrashReportHint, in session: DocumentSession) {
        guard session.canNavigateWorkspace, session.toolWorkspace == .diagnostics, session.sheet == nil, available(hint, in: session) else { return }
        stop()
        session.releaseInput(preservingPreview: true)
        session.look(at: hint.position.vector + 0.5)
    }

    func inspect(_ hint: CrashReportHint, in session: DocumentSession, editing: EditingSession) {
        guard available(hint, in: session) else { return }
        let navigation = session.workspaceRevision
        let input = session.sceneInputRevision
        work.start { [self] ticket in
            let current: @MainActor () -> Bool = {
                self.work.accepts(ticket) && session.editing === editing && session.toolWorkspace == .diagnostics && session.canNavigateWorkspace
                    && session.sheet == nil && session.workspaceRevision == navigation && session.sceneInputRevision == input
                    && self.available(hint, in: session) && !editing.busy && !editing.fileBusy && editing.preview == nil
            }
            guard current() else { return }
            do {
                if hint.target == .player {
                    await session.players.loadIfNeeded()
                    guard current() else { return }
                    guard let uuid = hint.uuid,
                        let profile = session.players.profiles.first(where: { UUID(uuidString: $0.id) == uuid })
                    else {
                        status = "This report describes a saved player. Choose that profile in Players; coordinates alone do not identify it."
                        WorkspaceCommand.players.perform(in: session)
                        return
                    }
                    guard await session.players.choose(profile.id, accepting: current), current() else { return }
                    session.openPlayerDataEditor()
                    inspectedHint = hint.id
                    returnContext = session.activeDataContext?.id
                    return
                }
                let revision = await editing.document.revision
                let column = try await editing.document.column(hint.position.column)
                guard await editing.document.revision == revision, current() else { return }
                let entities =
                    (hint.target == .block ? [] : column?.entities ?? []).filter { entity in
                        guard (try? EntityTree.block(entity.data)) == hint.position,
                            hint.identity.map({ $0 == entity.id }) ?? true
                        else { return false }
                        if let uuid = hint.uuid { return EntityIdentity(entity.data)?.uuid == uuid }
                        return true
                    }
                if entities.count == 1 {
                    guard editing.select(entities[0]) else {
                        status = "The reported entity could not be selected; inspect the current world again"
                        return
                    }
                } else if entities.count > 1 {
                    status = "Several entities share this location; use Find objects to choose the exact target"
                    return
                } else if hint.target == .entity || hint.uuid != nil {
                    status =
                        hint.uuid == nil
                        ? "The reported entity is not at this location in the current world"
                        : "The reported entity UUID is not at this location in the current world"
                    return
                } else {
                    let state = column?.sections[hint.position.section]?.state(hint.position.x & 15, hint.position.y & 15, hint.position.z & 15)
                    let object = column?.blockEntities.first { $0.position == hint.position }
                    if let identity = hint.identity, state?.name != identity, object?.data["id"]?.text != identity {
                        status = "The reported object is not at this location in the current world"
                        return
                    }
                    editing.choose(hint.position, extending: false)
                }
                inspectedHint = hint.id
                session.openDataEditor()
                returnContext = session.activeDataContext?.id
            } catch is CancellationError {} catch {
                if current() { status = error.localizedDescription }
            }
        }
    }
}

struct CrashReportPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var report: CrashReportReview
    @State private var pageIndex = 0
    let maximumHeight: CGFloat

    init(session: DocumentSession, editing: EditingSession, maximumHeight: CGFloat = 420) {
        self.session = session
        self.editing = editing
        self.maximumHeight = maximumHeight
        report = session.crashReport
    }

    var body: some View {
        let editorHeight = min(160, max(72, maximumHeight / 3))
        let page = ListPage(index: pageIndex, total: report.hints.count, size: 3)
        VStack(alignment: .leading, spacing: 8) {
            PixelActionGroup {
                IconActionButton("folder", title: "Open report…", detail: "Choose a Minecraft crash report to inspect. Reading it does not change world files.")
                { report.open(in: session, editing: editing) }
                .disabled(report.running)
                TextActionButton(
                    report.running ? "Stop" : "Find locations", symbol: report.running ? "stop.fill" : "magnifyingglass",
                    detail: report.running ? "Stop reading this report." : "Read the explicit positions in this report.",
                    disabledReason: !report.running && report.text.isEmpty ? "Paste or open a crash report first" : nil, expands: true
                ) { report.running ? report.stop() : report.parse(in: session) }.frame(width: 112)
                Toggle("Use current dimension", isOn: $report.useCurrentDimension).font(Appearance.note)
                    .hoverHint(
                        "Use current dimension\nWhen a report omits its dimension, interpret its coordinates in the current dimension. The report and world stay unchanged."
                    )
            }
            TextEditor(text: $report.text).font(.system(size: 12, design: .monospaced)).modifier(PixelTextEditorAppearance())
                .accessibilityLabel("Crash report text").frame(height: editorHeight)
            PanelNote(report.status).lineLimit(2).hoverHint(report.status)
            if !report.hints.isEmpty {
                ContentSizedScrollView(maximumHeight: max(44, maximumHeight - editorHeight - 110 - (page.count > 1 ? 32 : 0))) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        PanelNote("Verify the current object before editing. Report locations are clues.")
                        ForEach(page.rows, id: \.self) { location(report.hints[$0]) }
                    }
                }
                ListPageControls(page, subject: "locations") { pageIndex = $0 }
            }
        }.padding(12).frame(maxHeight: maximumHeight, alignment: .topLeading)
            .onChange(of: page.index) { _, value in pageIndex = value }
            .onDisappear { report.stop() }
    }

    private func location(_ hint: CrashReportHint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Appearance.grid * 2) {
                PositionCoordinates(position: hint.position.vector, integral: true)
                Text(hint.dimension ?? "Dimension unspecified").font(Appearance.note)
            }
            if let identity = hint.identity { Text(identity).textSelection(.enabled) }
            if let uuid = hint.uuid { Text(uuid.uuidString).font(Appearance.note).textSelection(.enabled) }
            Text(hint.excerpt).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            PixelActionGroup {
                IconActionButton(
                    "location", title: "Go to", detail: "Move the camera to this reported position and keep the report open."
                ) { report.goTo(hint, in: session) }.disabled(!report.available(hint, in: session))
                IconActionButton(
                    "magnifyingglass", title: "Inspect current object",
                    detail: "Open Properties for the object currently at this reported position."
                ) { report.inspect(hint, in: session, editing: editing) }.disabled(
                    !report.available(hint, in: session) || editing.busy || editing.fileBusy || editing.preview != nil)
            }
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Appearance.input)
    }
}
