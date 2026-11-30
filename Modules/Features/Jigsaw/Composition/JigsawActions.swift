import AppKit
import Foundation
import Jigsaw
import JigsawCore
import UniformTypeIdentifiers
import WorldModel

enum JigsawRuntimeFile { case java, server, eula }

extension DocumentSession {
    func closeJigsawProject() {
        guard workshop.isJigsawRoom, !application.jigsawCommandBusy, !application.jigsaw.busy else { return }
        let root = applicationRoot
        let scene = root.jigsawAssemblyDocument
        root.jigsawSettingsShown = false
        root.jigsawAssemblyDocument = nil
        application.jigsaw.closeProject()
        workshop.showJigsaw(from: root)
        if let scene { Task { await scene.shutdown() } }
    }

    func showJigsaw() {
        guard workshop.isJigsawRoom || editing == nil || canChangeEditorMode else { return }
        workshop.showJigsaw(from: self)
    }

    func openJigsawExample() {
        runJigsawCommand {
            let previous = self.application.jigsaw.identifier
            try await self.application.jigsaw.openExample().value
            await self.finishJigsawReplacement(previous)
        }
    }

    func showMinecraftJigsawExamples() {
        let workspace = application.jigsaw
        guard !workspace.busy, !application.jigsawCommandBusy else { return }
        showJigsaw()
        guard workshop.isJigsawRoom else { return }
        workspace.browsingMinecraftExamples = true
    }

    func importMinecraftJigsawExample(_ example: JigsawMinecraftExample) {
        runJigsawCommand {
            let workspace = self.application.jigsaw
            guard self.workshop.isJigsawRoom, workspace.browsingMinecraftExamples else { return }
            if let reason = example.unavailableReason { throw WorldError.invalid(reason) }
            guard let client = self.client else { throw WorldError.invalid("Choose the Minecraft Java 1.21.1 client in Resources first") }
            let previous = workspace.identifier
            let navigation = self.workspaceRevision
            try await workspace.importMinecraftExample(example.id, client: client) {
                !self.closing && self.client == client && self.workspaceRevision == navigation && self.workshop.isJigsawRoom
                    && workspace.browsingMinecraftExamples
            }.value
            await self.finishJigsawReplacement(previous)
        }
    }

    func openJigsawProject() {
        runJigsawCommand {
            let panel = NSOpenPanel()
            panel.title = "Open Jigsaw"
            panel.allowedContentTypes = [.zip, .data, .json]
            panel.canChooseDirectories = true
            guard let file = await self.chooseFile(panel) else { return }
            try await self.openJigsawFileNow(file)
        }
    }

    func openJigsawFile(_ file: URL) {
        applicationRoot.runJigsawCommand { try await self.applicationRoot.openJigsawFileNow(file) }
    }

    func openJigsawFileNow(_ file: URL) async throws {
        let previous = application.jigsaw.identifier
        try await application.jigsaw.open(file).value
        if !application.jigsaw.importChoices.isEmpty {
            workshop.showJigsaw(from: self)
            return
        }
        if application.jigsaw.identifier != previous, let opened = application.jigsaw.file {
            preferences.rememberOpened(opened, kind: .jigsaw)
        }
        await finishJigsawReplacement(previous)
    }

    func chooseJigsawStructure(_ id: String) {
        runJigsawCommand {
            let previous = self.application.jigsaw.identifier
            try await self.application.jigsaw.chooseImportedStructure(id).value
            if self.application.jigsaw.identifier != previous, let opened = self.application.jigsaw.file {
                self.preferences.rememberOpened(opened, kind: .jigsaw)
            }
            await self.finishJigsawReplacement(previous)
        }
    }

    func chooseJigsawRuntimeFile(_ kind: JigsawRuntimeFile) {
        runJigsawCommand {
            let panel = NSOpenPanel()
            panel.title =
                switch kind {
                case .java: "Choose Java 21 bin/java"
                case .server: "Choose the Minecraft 1.21.1 server JAR"
                case .eula: "Choose your accepted Minecraft eula.txt"
                }
            guard let file = await self.chooseFile(panel) else { return }
            let workspace = self.application.jigsaw
            switch kind {
            case .java: workspace.runtimeJava = file
            case .server: workspace.runtimeServer = file
            case .eula: workspace.runtimeEula = file
            }
            self.application.preferences.jigsawRuntime = [
                "java": workspace.runtimeJava, "server": workspace.runtimeServer, "eula": workspace.runtimeEula,
            ].compactMapValues { $0 }
        }
    }

    private func finishJigsawReplacement(_ previous: UUID) async {
        let workspace = application.jigsaw
        guard workspace.identifier != previous, !closing, !Task.isCancelled else { return }
        if workspace.project?.assembly == nil {
            let old = applicationRoot.jigsawAssemblyDocument
            applicationRoot.jigsawAssemblyDocument = nil
            await old?.shutdown()
        }
        if workspace.project?.assembly != nil {
            do { try await showJigsawAssemblyNow() } catch { workspace.report(error) }
        } else {
            workshop.showJigsaw(from: self)
        }
    }

    func runJigsawCommand(_ work: @escaping @MainActor () async throws -> Void) {
        guard !application.jigsawCommandBusy, !application.jigsaw.busy else { return }
        application.jigsawCommandBusy = true
        application.jigsawCommandTask = Task { [self] in
            let previousPresentation = application.jigsaw.present
            application.jigsaw.present = { [weak self] value, scene, id, revision, details, accept in
                guard let self, !closing else { throw CancellationError() }
                try await installJigsawPresentation(value, prepared: scene, project: id, revision: revision, details: details, accept: accept)
            }
            defer {
                application.jigsaw.present = previousPresentation
                application.jigsawCommandBusy = false
                application.jigsawCommandTask = nil
            }
            do {
                try Task.checkCancellation()
                try await work()
            } catch is CancellationError {} catch { application.jigsaw.report(error) }
        }
    }
}
