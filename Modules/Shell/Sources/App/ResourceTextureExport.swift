import AppKit
import Assets
import Concurrency
import UniformTypeIdentifiers

extension DocumentSession {
    func exportTexture(_ texture: ResourceTexture) {
        guard canNavigateWorkspace, sheet == nil || sheet == .reference, let source = editing else { return }
        let generation = dialogs.generation
        Task { [weak source] in
            guard let source, editing === source, dialogs.generation == generation else { return }
            await exportTexture(texture, choosing: { await chooseFile($0, allowingAttachedSheet: sheet == .reference) })
        }
    }

    func exportTexture(_ texture: ResourceTexture, choosing choose: (NSSavePanel) async -> URL?) async {
        guard canNavigateWorkspace, sheet == nil || sheet == .reference else { return }
        let source = editing
        releaseInput()
        let panel = NSSavePanel()
        panel.title = "Save original PNG"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = URL(fileURLWithPath: texture.id).lastPathComponent
        guard let file = await choose(panel), editing === source, canNavigateWorkspace,
            sheet == nil || sheet == .reference, !Task.isCancelled
        else { return }
        do { try await WorkPool.inventory.run { try texture.png.write(to: file, options: .atomic) } } catch is CancellationError {} catch {
            issues.report("Unable to save the texture: " + error.localizedDescription)
        }
    }
}
