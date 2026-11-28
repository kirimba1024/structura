import Concurrency
import DataUI
import Diagnostics
import Editing
import Formats
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import UniformTypeIdentifiers
import Voxel
import WorldModel

struct CrashReportPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @State private var text = ""
    @State private var hints: [CrashReportHint] = []
    @State private var status = "Paste a crash report or open a text file. Coordinates are clues; inspect the current object before editing."
    @State private var useCurrentDimension = false
    @State private var running = false
    @State private var work = LatestTask()
    private static let worker = WorkPool(name: "Crash report", count: 1, priority: .maintenance)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PixelActionGroup {
                IconActionButton("folder", title: "Open report…", detail: "Choose a Minecraft crash report to inspect. Reading it does not change world files.")
                { open() }
                IconActionButton(
                    running ? "stop.fill" : "magnifyingglass", title: running ? "Stop report search" : "Find report locations",
                    detail: "Read coordinate clues from the crash report. This does not change the current world."
                ) { running ? stop() : parse() }
                Toggle("Use current dimension", isOn: $useCurrentDimension).font(Appearance.note)
                    .hoverHint(
                        "Use current dimension\nWhen a report omits its dimension, interpret its coordinates in the current dimension. The report and world stay unchanged."
                    )
            }
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).modifier(PixelTextEditorAppearance()).frame(height: 160)
            PanelNote(status)
            ForEach(hints) { hint in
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
                            "location", title: "Go to", detail: "Move the camera to this reported position. The current world contents stay unchanged."
                        ) { session.goToObject(hint.position.vector + 0.5) }.disabled(!available(hint))
                        IconActionButton(
                            "magnifyingglass", title: "Inspect current object",
                            detail: "Inspect the currently saved object at this reported position. Reading the report does not apply changes."
                        ) { inspect(hint) }.disabled(!available(hint) || editing.busy || editing.fileBusy || editing.preview != nil)
                    }
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Appearance.input)
            }
            PanelNote(
                "Export the selected object or structure before a repair. Preview changes, then Apply and Save world. A report may refer to an older world state; the listed object is not a proven cause."
            )
        }.padding(12).onDisappear { stop() }
    }

    private func available(_ hint: CrashReportHint) -> Bool {
        hint.dimension.map { $0 == session.dimensionID } ?? useCurrentDimension
    }

    private func stop() {
        work.cancel()
        running = false
    }

    private func parse() {
        let source = text
        running = true
        work.start { ticket in
            defer { if work.accepts(ticket) { running = false } }
            do {
                let result = try await Self.worker.runCancellable { check in try CrashReportHints.parse(source, check: check) }
                guard work.accepts(ticket), text == source else { return }
                hints = result
                status =
                    result.isEmpty
                    ? "No supported coordinate fields found. Copy explicit locations into Find objects or Go to."
                    : "\(result.count) explicit locations · current dimension: \(session.dimensionID)"
            } catch { if work.accepts(ticket) { status = error.localizedDescription } }
        }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .text]
        running = true
        work.start { ticket in
            defer { if work.accepts(ticket) { running = false } }
            guard let file = await session.chooseFile(panel), work.accepts(ticket), session.editing === editing else { return }
            do {
                let source = try await Self.worker.run {
                    guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 1 << 20 else {
                        throw WorldError.invalid("Crash reports support up to 1 MiB")
                    }
                    return try String(contentsOf: file, encoding: .utf8)
                }
                guard work.accepts(ticket), session.editing === editing else { return }
                text = source
                hints = []
                status = "Report loaded; Find locations extracts explicit coordinates."
            } catch { if work.accepts(ticket) { status = error.localizedDescription } }
        }
    }

    private func inspect(_ hint: CrashReportHint) {
        work.start { ticket in
            do {
                let revision = await editing.document.revision
                let column = try await editing.document.column(hint.position.column)
                guard work.accepts(ticket), session.editing === editing, available(hint), !editing.busy, !editing.fileBusy, editing.preview == nil,
                    await editing.document.revision == revision
                else { return }
                let entities =
                    column?.entities.filter { entity in
                        guard (try? EntityTree.block(entity.data)) == hint.position,
                            hint.identity.map({ $0 == entity.id }) ?? true
                        else { return false }
                        if let uuid = hint.uuid { return EntityIdentity(entity.data)?.uuid == uuid }
                        return true
                    } ?? []
                if entities.count == 1 {
                    editing.selectCreature(entities[0])
                    await editing.waitForSelection(includingEntityShape: false)
                } else if entities.count > 1 {
                    status = "Several entities share this location; use Find objects to choose the exact target"
                    return
                } else if hint.uuid != nil {
                    status = "The reported entity UUID is not at this location in the current world"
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
                guard work.accepts(ticket), session.editing === editing else { return }
                if entities.count == 1, !editing.isSelected(entities[0]) {
                    status = "The reported entity could not be selected; inspect the current world again"
                    return
                }
                session.openDataEditor()
            } catch { status = error.localizedDescription }
        }
    }
}
