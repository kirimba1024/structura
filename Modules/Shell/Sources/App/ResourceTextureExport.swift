import Assets
import Concurrency
import AppKit
import UniformTypeIdentifiers

extension DocumentSession {
    func exportTexture(_ texture: ResourceTexture) {
        guard canNavigateWorkspace,sheet == nil else { return }
        releaseInput()
        let panel = NSSavePanel()
        panel.title = "Save original PNG"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = URL(fileURLWithPath: texture.id).lastPathComponent
        Task {
            guard let file = await chooseFile(panel) else { return }
            do { try await WorkPool.inventory.run { try texture.png.write(to: file,options: .atomic) } }
            catch is CancellationError {}
            catch { issues.report("Unable to save the texture: "+error.localizedDescription) }
        }
    }
}
