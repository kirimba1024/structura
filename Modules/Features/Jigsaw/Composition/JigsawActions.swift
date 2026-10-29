import AppKit
import Document
import Editing
import FileIO
import Formats
import Jigsaw
import JigsawCore
import UniformTypeIdentifiers
import Voxel
import WorldModel

enum JigsawRuntimeFile { case java, server, eula, world }

extension DocumentSession {
    var editsJigsawPart: Bool {
        jigsawPartID != nil && jigsawProjectID == application.jigsaw.identifier && editing?.structure != nil
    }

    func showJigsaw() {
        guard canChangeEditorMode else { return }
        let workspace = application.jigsaw
        if workspace.processorInputText != workspace.processorOriginalText {
            workspace.section = .processors
        } else if workspace.connectorInput != workspace.connectorOriginal {
            workspace.section = .parts
        }
        if workshop.isJigsawRoom { return }
        workshop.showJigsaw(from: self)
    }

    func newJigsawProject(id: String, example: Bool = false) {
        runJigsawCommand {
            guard await self.confirmJigsawReplacement() else { return }
            let previous = self.application.jigsaw.identifier
            if example {
                self.application.jigsaw.createExample(id: id)
                await self.application.jigsaw.waitUntilIdle()
            } else {
                try self.application.jigsaw.create(id: id)
            }
            await self.finishJigsawReplacement(previous)
        }
    }

    func showNewJigsawProject() {
        application.jigsaw.newProjectName = "My structures"
        application.jigsaw.creatingProject = true
        application.jigsaw.graphExpanded = true
        showJigsaw()
    }

    func showMinecraftJigsawExamples() {
        if applicationRoot !== self { applicationRoot.showMinecraftJigsawExamples(); return }
        let workspace = application.jigsaw
        guard !workspace.busy, !application.jigsawCommandBusy else { return }
        if workspace.project != nil, !workspace.browsingMinecraftExamples {
            workspace.newProjectName = String((workspace.project?.title ?? "My structures").prefix(75)) + " copy"
        }
        showJigsaw()
        workspace.browsingMinecraftExamples = true
        workspace.graphExpanded = true
    }

    func importMinecraftJigsawExample(_ example: JigsawMinecraftExample) {
        if applicationRoot !== self { applicationRoot.importMinecraftJigsawExample(example); return }
        runJigsawCommand {
            let workspace = self.application.jigsaw
            guard self.workshop.isJigsawRoom, workspace.browsingMinecraftExamples else { return }
            let name = try JigsawNames.checked(workspace.newProjectName)
            if let reason = example.unavailableReason { throw WorldError.invalid(reason) }
            guard let client = self.client else { throw WorldError.invalid("Choose the Minecraft Java 1.21.1 client in Resources first") }
            guard await self.confirmJigsawReplacement() else { return }
            let previous = workspace.identifier, navigation = self.workspaceRevision
            workspace.importMinecraftExample(example.id, client: client, name: name) {
                return !self.closing && self.client == client && self.workspaceRevision == navigation && self.workshop.isJigsawRoom && workspace.browsingMinecraftExamples
            }
            await workspace.waitUntilIdle()
            let imported = workspace.identifier, revision = workspace.revision
            guard imported != previous else { return }
            let accepts: @MainActor @Sendable () -> Bool = {
                !self.closing && self.client == client && self.workspaceRevision == navigation && self.workshop.isJigsawRoom &&
                    workspace.identifier == imported && workspace.revision == revision
            }
            await self.finishJigsawReplacement(previous, reveal: accepts)
            guard accepts(), let part = workspace.selectedPart else { return }
            try await self.editJigsawPartNow(part)
            if workspace.identifier == imported, self.workshop.isJigsawRoom, self.applicationRoot.jigsawDocument?.jigsawPartID == part {
                workspace.graphExpanded = false
            }
        }
    }

    func newJigsawProject(name: String, example: Bool = false) {
        runJigsawCommand {
            let named = try JigsawNames.project(name)
            guard await self.confirmJigsawReplacement() else { return }
            let workspace = self.application.jigsaw, previous = workspace.identifier
            if example {
                workspace.createExample(id: named.id, name: named.title)
                await workspace.waitUntilIdle()
            } else { try workspace.create(name: name) }
            await self.finishJigsawReplacement(previous)
        }
    }

    func captureNamedJigsawPart() {
        do {
            guard let project = application.jigsaw.project else { return }
            let name = try JigsawNames.checked(application.jigsaw.newPartName)
            captureJigsawSelection(id: try JigsawNames.partID(name, in: project), name: name)
        } catch { application.jigsaw.report(error) }
    }

    func importNamedJigsawPart() {
        do {
            guard let project = application.jigsaw.project else { return }
            let name = try JigsawNames.checked(application.jigsaw.newPartName)
            importJigsawPart(id: try JigsawNames.partID(name, in: project), name: name)
        } catch { application.jigsaw.report(error) }
    }

    func openJigsawProject() {
        runJigsawCommand {
            guard await self.confirmJigsawReplacement() else { return }
            let panel = NSOpenPanel()
            panel.title = "Open jigsaw project"
            panel.allowedContentTypes = [.json, .data]
            guard let file = await self.chooseFile(panel) else { return }
            let previous = self.application.jigsaw.identifier
            self.application.jigsaw.open(file)
            await self.application.jigsaw.waitUntilIdle()
            if !self.application.jigsaw.error.isEmpty { throw WorldError.invalid(self.application.jigsaw.error) }
            await self.finishJigsawReplacement(previous)
        }
    }

    func importJigsawPack() {
        runJigsawCommand {
            guard await self.confirmJigsawReplacement() else { return }
            let panel = NSOpenPanel()
            panel.title = "Import datapack: choose its worldgen/structure JSON"
            panel.allowedContentTypes = [.json]
            guard let file = await self.chooseFile(panel) else { return }
            let previous = self.application.jigsaw.identifier
            self.application.jigsaw.importPack(file)
            await self.application.jigsaw.waitUntilIdle()
            await self.finishJigsawReplacement(previous)
        }
    }

    func captureJigsawSelection(id: String, name: String? = nil) {
        let source = workshop.isJigsawRoom ? workshop.jigsawReturnDocument : self
        guard let editing = source?.editing, !application.jigsaw.busy, !application.jigsawCommandBusy, application.jigsaw.project != nil else { return }
        guard !application.jigsaw.hasPendingInput else {
            application.jigsaw.report(WorldError.invalid("Apply or discard pending jigsaw fields first"))
            return
        }
        let project = application.jigsaw.identifier
        let files = editing.files
        let structure = editing.structure
        let area = editing.isolation ?? editing.selection ?? editing.documentBounds
        guard let area else {
            application.jigsaw.report(WorldError.invalid("Select a cuboid or open a structure first"))
            return
        }
        if application.jigsaw.project?.parts.contains(where: { $0.id == (try? JigsawID.canonical(id)) }) == true {
            application.jigsaw.report(WorldError.invalid("This part ID already exists. Edit or update that part, or choose a new ID."))
            return
        }
        guard editing.preview == nil, !editing.objectModel.drafts.isDirty else {
            application.jigsaw.report(WorldError.invalid("Apply or cancel pending changes before capturing a part"))
            return
        }
        editing.prepareAction("Capture jigsaw part") { document, _ in
            let snapshot = try await document.readSelection(SelectionRequest(selection: area))
            return try await files.runCancellable { check in
                if let structure, structure.root["size"] != nil, structure.root["Version"] == nil, structure.root["Regions"] == nil {
                    let destination = structure.file.deletingPathExtension().appendingPathExtension("nbt")
                    let data = try structure.encoded(snapshot.value, to: destination, extent: area, output: .game)
                    return (try JigsawPart(id: id, template: data, check: check), [String]())
                }
                let warnings = structure.map { StructureConversionLoss.warnings($0.root, blocks: $0.blocks, paletteIndex: $0.paletteIndex) } ?? []
                return (try JigsawPart(id: id, clipboard: snapshot.value, check: check), warnings)
            }
        } receive: { [weak self] result in
            guard let self, self.application.jigsaw.identifier == project else { throw CancellationError() }
            let (part, warnings) = result
            try self.application.jigsaw.installPart(part, name: name)
            for warning in warnings { self.issues.report("Jigsaw part " + part.id + ": " + warning) }
            self.runJigsawCommand { try await self.editJigsawPartNow(part.id) }
        }
    }

    func editJigsawPart(_ id: String, point: BlockPosition? = nil) {
        runJigsawCommand {
            try await self.editJigsawPartNow(id)
            if let point, let child = self.applicationRoot.jigsawDocument, child.jigsawPartID == id {
                let origin = child.editing?.documentBounds?.lower ?? .zero
                let position = BlockPosition(x: origin.x + point.x, y: origin.y + point.y, z: origin.z + point.z)
                child.editing?.select(BlockSelection(position, position))
            }
        }
    }

    func importJigsawPart(id: String, name: String? = nil) {
        runJigsawCommand {
            let workspace = self.application.jigsaw
            let generation = workspace.identifier
            guard !workspace.hasPendingInput, let editing = self.editing else { throw WorldError.invalid("Apply or discard pending jigsaw fields first") }
            let canonical = try JigsawID.canonical(id)
            guard workspace.project?.parts.contains(where: { $0.id == canonical }) == false else { throw WorldError.invalid("Choose a new part ID") }
            let panel = NSOpenPanel()
            panel.title = "Import Minecraft 1.21.1 structure template"
            panel.allowedContentTypes = [.data]
            guard let file = await self.chooseFile(panel) else { return }
            let part = try await editing.files.runCancellable { check in
                let data = try BoundedFile.read(file, limit: 8 << 20, reason: "Jigsaw template exceeds 8 MiB")
                return try JigsawPart(id: canonical, template: data, check: check)
            }
            guard workspace.identifier == generation else { throw CancellationError() }
            try workspace.installPart(part, name: name)
            try await self.editJigsawPartNow(part.id)
        }
    }

    func editJigsawPartNow(_ id: String) async throws {
        let workspace = application.jigsaw
        let project = workspace.identifier
        guard let part = workspace.project?.parts.first(where: { $0.id == id }), let editing else { return }
        if let child = applicationRoot.jigsawDocument, child.editsJigsawPart, child.jigsawPartID == id {
            workshop.showJigsaw(from: self)
            return
        }
        guard !workspace.hasPendingInput else { throw WorldError.invalid("Apply or discard pending jigsaw fields before changing parts") }
        let file = try await editing.files.run { try JigsawProjectFiles.editingFile(part) }
        do {
            guard workspace.identifier == project, !closing else { throw CancellationError() }
            try await workshop.openJigsawPart(file)
            guard let child = applicationRoot.jigsawDocument, child.editing?.structure?.file == file, workspace.identifier == project else {
                try? await editing.files.run { try JigsawProjectFiles.removeEditingFile(file) }
                return
            }
            child.jigsawPartID = id
            child.jigsawProjectID = project
            workspace.selectedPart = id
            workspace.graphSelection = "part:" + id
            workspace.discardInput()
            workspace.shown = true
            child.revealSidePanels()
            child.editing?.selectDocument()
            if let revision = await child.editing?.document.revision { workspace.markPartRevision(revision, part: id) }
        } catch {
            try? await editing.files.run { try JigsawProjectFiles.removeEditingFile(file) }
            throw error
        }
    }

    func releaseJigsawFile() async {
        guard jigsawPartID != nil, let editing, let file = editing.structure?.file else { return }
        try? await editing.files.run { try JigsawProjectFiles.removeEditingFile(file) }
    }

    func saveJigsawProject() { runJigsawCommand { try await self.saveJigsawProjectNow() } }

    func saveJigsawProjectNow() async throws {
        let workspace = application.jigsaw
        let project = workspace.identifier
        guard workspace.project != nil else { return }
        guard !workspace.hasPendingInput else { throw WorldError.invalid("Apply or discard pending jigsaw fields before saving") }
        if workspace.busy { await workspace.waitUntilIdle() }
        try await synchronizeJigsawPart(saveDocument: true)
        guard workspace.identifier == project else { throw CancellationError() }
        var file = workspace.file
        if file == nil {
            let panel = NSSavePanel()
            panel.title = "Save jigsaw project"
            panel.nameFieldStringValue = "Structures.structurajigsaw"
            panel.canCreateDirectories = true
            file = await chooseFile(panel)
        }
        guard let file else { throw CancellationError() }
        guard workspace.identifier == project else { throw CancellationError() }
        workspace.save(to: file)
        await workspace.waitUntilIdle()
        guard workspace.error.isEmpty else { throw WorldError.invalid(workspace.error) }
    }

    func synchronizeJigsawPart(saveDocument: Bool = false) async throws {
        let workspace = application.jigsaw
        guard !workspace.hasPendingInput else { throw WorldError.invalid("Apply or discard pending jigsaw fields first") }
        guard let child = applicationRoot.jigsawDocument, child.editsJigsawPart, let id = child.jigsawPartID, let editing = child.editing else { return }
        let project = workspace.identifier
        guard editing.preview == nil, !editing.objectModel.drafts.isDirty else { throw WorldError.invalid("Apply or cancel this part's pending changes first") }
        await editing.settleAcceptedChanges()
        if saveDocument { try await editing.saveUnsavedChanges(refreshView: false) }
        guard let bounds = await editing.document.bounds else { return }
        let snapshot = try await editing.document.readSelection(SelectionRequest(selection: bounds))
        let source = editing.structure
        let result = try await editing.files.runCancellable { check in
            let data = try source.map { try $0.encoded(snapshot.value, to: $0.file, extent: bounds, output: .game) }
            return try data.map { try JigsawPart(id: id, template: $0, check: check) } ?? JigsawPart(id: id, clipboard: snapshot.value, check: check)
        }
        guard workspace.identifier == project, child.editing === editing, await editing.document.revision == snapshot.revision else {
            throw CancellationError()
        }
        try workspace.installPart(result)
        workspace.markPartRevision(snapshot.revision, part: id)
    }

    func updateJigsawPart() { runJigsawCommand { try await self.synchronizeJigsawPart() } }

    func chooseJigsawRuntimeFile(_ kind: JigsawRuntimeFile) {
        runJigsawCommand {
            let panel = NSOpenPanel()
            panel.title =
                switch kind {
                case .java: "Choose Java 21 bin/java"
                case .server: "Choose the Minecraft 1.21.1 server JAR"
                case .eula: "Choose your accepted Minecraft eula.txt"
                case .world: "Choose a Minecraft 1.21.1 world to copy"
                }
            panel.canChooseDirectories = kind == .world
            panel.canChooseFiles = kind != .world
            guard let file = await self.chooseFile(panel) else { return }
            let workspace = self.application.jigsaw
            switch kind {
            case .java: workspace.runtimeJava = file
            case .server: workspace.runtimeServer = file
            case .eula: workspace.runtimeEula = file
            case .world: workspace.runtimeWorld = file
            }
        }
    }

    func testJigsaw() {
        runJigsawCommand {
            let workspace = self.application.jigsaw
            guard let java = workspace.runtimeJava, let server = workspace.runtimeServer, let eula = workspace.runtimeEula,
                let seed = Int64(workspace.runtimeSeed)
            else { throw WorldError.invalid("Choose Java 21, the server JAR, your accepted EULA and a 64-bit seed") }
            try await self.synchronizeJigsawPart()
            var config = JigsawRuntimeConfiguration(java: java, server: server, eula: eula)
            config.mode = workspace.runtimeMode
            config.sourceWorld = workspace.runtimeWorld
            config.seed = seed
            config.point = BlockPosition(x: workspace.runtimeX, y: workspace.runtimeY, z: workspace.runtimeZ)
            workspace.test(config)
            await workspace.waitUntilIdle()
        }
    }

    func exportJigsaw(modResources: Bool) {
        runJigsawCommand {
            let workspace = self.application.jigsaw
            let project = workspace.identifier
            try await self.synchronizeJigsawPart()
            let panel = NSSavePanel()
            panel.title = modResources ? "Export mod resources to a new folder" : "Export datapack to a new folder"
            panel.nameFieldStringValue = "Jigsaw pack"
            panel.canCreateDirectories = true
            guard let target = await self.chooseFile(panel), workspace.identifier == project else { return }
            workspace.export(to: target, modResources: modResources)
            await workspace.waitUntilIdle()
        }
    }

    func applyJigsawConnector(_ connector: JigsawConnector, baseline: UInt64) {
        guard editsJigsawPart, let editing, !editing.busy else { return }
        let point = connector.point
        let files = editing.files
        editing.prepareAction("Set jigsaw connector") { document, _ in
            guard await document.revision == baseline else { throw WorldError.invalid("The part changed; read the connector again before applying") }
            let selection = BlockSelection(point, point)
            let snapshot = try await document.readSelection(SelectionRequest(selection: selection))
            let block = try await files.run {
                guard let state = snapshot.value.state(.zero) else { throw WorldError.invalid("This cell is omitted") }
                return try connector.block(preserving: state.name == "minecraft:jigsaw" ? snapshot.value.objects.first?.data : nil)
            }
            return EditProposal.edit(RegionEdit(selection: selection, state: .air, clipboard: block), label: "Set jigsaw connector")
        } receive: { [weak self, weak editing] proposal in
            guard let self, let editing else { return }
            if editing.submit(proposal, immediately: editing.brushModel.applyImmediately) {
                self.application.jigsaw.acceptedConnector(connector)
            }
        }
    }

    private func confirmJigsawReplacement() async -> Bool {
        guard !application.jigsaw.hasPendingInput else {
            application.jigsaw.report(WorldError.invalid("Apply or discard pending jigsaw fields before changing projects"))
            return false
        }
        guard application.jigsaw.isDirty || applicationRoot.jigsawDocument?.editing?.hasUnsavedChanges == true else { return true }
        let project = application.jigsaw.identifier
        let revision = application.jigsaw.revision
        let child = applicationRoot.jigsawDocument
        await child?.editing?.settleCurrentAction()
        let partRevision = await child?.editing?.document.revision
        let alert = NSAlert()
        alert.messageText = "Save the current jigsaw project?"
        alert.informativeText = "The project stores its parts, pools and generation settings."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        let response = await dialogs.response(to: alert)
        guard application.jigsaw.identifier == project, application.jigsaw.revision == revision, applicationRoot.jigsawDocument === child,
            await child?.editing?.document.revision == partRevision
        else {
            application.jigsaw.report(WorldError.invalid("The project or part changed during confirmation; review the changes and try again"))
            return false
        }
        switch response {
        case .alertFirstButtonReturn:
            do {
                try await saveJigsawProjectNow()
                return !application.jigsaw.isDirty
            } catch {
                application.jigsaw.report(error)
                return false
            }
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    private func finishJigsawReplacement(_ previous: UUID, reveal: @MainActor () -> Bool = { true }) async {
        guard application.jigsaw.identifier != previous else { return }
        let root = applicationRoot
        if let child = root.jigsawDocument, child.jigsawProjectID == previous {
            root.jigsawDocument = nil
            await child.shutdown()
        }
        if reveal() { workshop.showJigsaw(from: self) }
    }

    func runJigsawCommand(_ work: @escaping @MainActor () async throws -> Void) {
        guard !application.jigsawCommandBusy, !application.jigsaw.busy else { return }
        application.jigsawCommandBusy = true
        application.jigsawCommandTask = Task { [self] in
            defer {
                application.jigsawCommandBusy = false
                application.jigsawCommandTask = nil
            }
            do { try await work() } catch is CancellationError {} catch { application.jigsaw.report(error) }
        }
    }
}
