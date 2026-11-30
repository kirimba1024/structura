import AppKit
import DataUI
import Editing
import Formats
import Foundation
import Meshing
import PixelUI
import UniformTypeIdentifiers

@MainActor enum WorkspaceFiles {
    static func choose(_ request: EditingFileRequest, using dialogs: WindowDialogs, preferences: WorkspacePreferences?) async -> URL? {
        let ticket = dialogs.generation
        switch request {
        case .pasteStructure:
            let panel = NSOpenPanel()
            panel.title = "Paste structure file"
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
            guard await dialogs.response(to: panel) == .OK, !Task.isCancelled, dialogs.generation == ticket else { return nil }
            return dialogs.selectedFile(in: panel)
        case .structure(let name, let sparse):
            let formats = SaveFormat.structures.filter { !sparse || StructureFileFormat(fileExtension: $0.fileExtension)?.preservesOmittedBlocks == true }
            return await FormatSavePanel.choose(
                dialogs: dialogs, generation: ticket, name: name, formats: formats,
                preferred: sparse ? "nbt" : preferences?.exportFormat(.structure),
                message: sparse
                    ? "This shape leaves gaps; .nbt, .snbt and .mcstructure keep them as untouched space." : "Blocks, block entities and creatures are saved.",
                remember: { preferences?.rememberExport($0, kind: .structure) })
        case .model(let name, let virtual):
            return await FormatSavePanel.choose(
                dialogs: dialogs, generation: ticket, name: name, formats: SaveFormat.models,
                preferred: preferences?.exportFormat(.model),
                message: virtual
                    ? "Saves the virtual structure as a 3D model."
                    : "Saves how the selected blocks look. Minecraft data such as chest contents stays in structure formats.",
                remember: { preferences?.rememberExport($0, kind: .model) })
        }
    }
}
