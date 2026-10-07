import SwiftUI
import UniformTypeIdentifiers
import Observation

@Observable @MainActor final class StructureWorkshop {
    private(set) var editor: EditorSession?
    var active = false
    private(set) var busy = false
    private weak var parent: EditorSession?
    private let files = WorkPool(name: "Structure workspace",count: 1)
    private var choosing = false

    init(parent: EditorSession) { self.parent = parent }
    var activeEditor: EditorSession? { active ? editor : nil }

    func createEmpty() {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(16,16,16),palette: [BlockState.air],indices: Array(repeating: 0,count: 4096),objects: [])
        choose(value,name: "Structure")
    }

    func editSelected() {
        guard let parent,let editing = parent.editing,!busy,!editing.busy,!editing.fileBusy else { return }
        if let virtual = editing.virtualStructure { choose(virtual.value,name: virtual.name); return }
        guard let request = editing.selectionRequest else { return }
        editing.fileAction("Preparing the structure workspace…") {
            let value = try await editing.document.readSelection(request)
            guard parent.editing === editing else { throw CancellationError() }
            self.choose(value.value,name: editing.selectionName)
        }
    }

    private func choose(_ value: BlockClipboard,name: String) {
        guard !busy,!choosing,let parent else { return }
        parent.releaseInput()
        let panel = NSSavePanel()
        panel.title = "Create structure workspace"
        panel.allowedContentTypes = [UTType(filenameExtension: "nbt") ?? .data]
        panel.nameFieldStringValue = name+".nbt"
        choosing = true
        Task {
            defer { choosing = false }
            guard let file = await parent.chooseFile(panel) else { return }
            do { try await create(value,to: file) }
            catch { parent.issues.report("Unable to create the structure workspace: \(error.localizedDescription)") }
        }
    }

    func create(_ value: BlockClipboard,to file: URL) async throws {
        guard !busy,let parent,!parent.closing else { return }
        busy = true
        defer { busy = false }
        let previous = editor,document = parent.editing
        if let previous,!(await previous.confirmClose()) { return }
        guard !parent.closing,editor === previous,parent.editing === document,!Task.isCancelled else { return }
        try await files.run { try StructureFormat.write(value,to: file) }
        await previous?.shutdown()
        guard !parent.closing,editor === previous,parent.editing === document,!Task.isCancelled else { return }
        let child = EditorSession(options: parent.options,issues: parent.issues,isWorkshop: true)
        child.applicationSession = parent.applicationRoot
        child.dialogs.window = parent.dialogs.window
        editor = child
        parent.releaseInput()
        active = true
        child.open(file,preparedMaterials: parent.editing?.exportMaterials)
    }

    func returnToDocument() {
        editor?.releaseInput()
        active = false
        parent?.focusScene?()
    }

    func useInDocument() async throws {
        guard !busy,let parent,let source = editor?.editing,let target = parent.editing,source.structure != nil else { return }
        busy = true
        defer { busy = false }
        await source.settleCurrentAction()
        guard source.preview == nil else { throw WorldError.invalid("Apply or cancel the preview before using the structure") }
        guard let bounds = await source.document.bounds else { return }
        let captured = try await source.document.readSelection(SelectionRequest(selection: bounds))
        guard parent.editing === target else { throw CancellationError() }
        target.showVirtual(captured.value,name: source.structure?.file.deletingPathExtension().lastPathComponent ?? "Structure")
        returnToDocument()
    }

    func close() async {
        guard !busy,let editor,await editor.confirmClose() else { return }
        returnToDocument()
        await editor.shutdown()
        self.editor = nil
    }
}

struct WorkshopContainer: View {
    @Bindable var session: EditorSession
    @Bindable var workshop: StructureWorkshop

    init(session: EditorSession) { self.session = session; workshop = session.workshop }

    var body: some View {
        VStack(spacing: 0) {
            if let editor = workshop.editor {
                HStack(spacing: 8) {
                    Text(workshop.active ? "Structure workspace" : "Structure workspace available").font(Appearance.note)
                    Spacer(minLength: 0)
                    if workshop.active {
                        Button("Back to document") { workshop.returnToDocument() }
                        Button("Use in document") {
                            Task {
                                do { try await workshop.useInDocument() }
                                catch { session.issues.report(error.localizedDescription) }
                            }
                        }.disabled(session.editing == nil || editor.editing == nil)
                    } else { Button("Resume workspace") { session.releaseInput(); workshop.active = true } }
                    Button("Close workspace") { Task { await workshop.close() } }
                }.disabled(workshop.busy).padding(.horizontal,8).frame(height: 36).background(Appearance.paper)
                    .buttonStyle(PixelButtonStyle())
            }
            WorkspaceView(session: workshop.activeEditor ?? session)
        }.onChange(of: workshop.active) { _,_ in updateTitle() }
            .onChange(of: (workshop.activeEditor ?? session).title,initial: true) { _,_ in updateTitle() }
    }

    private func updateTitle() {
        session.dialogs.window?.title = (workshop.activeEditor ?? session).title
    }
}
