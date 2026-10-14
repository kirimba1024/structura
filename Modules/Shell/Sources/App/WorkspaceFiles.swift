import Editing
import DataUI
import PixelUI
import Formats
import Meshing
import Foundation
import AppKit
import UniformTypeIdentifiers

@MainActor enum WorkspaceFiles {
    static func choose(_ request: EditingFileRequest,using dialogs: WindowDialogs,preferences: (any ToolPreferences)?) async -> URL? {
        let ticket = dialogs.generation
        switch request {
        case .importStructure:
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
            guard await dialogs.response(to: panel) == .OK,!Task.isCancelled,dialogs.generation == ticket else { return nil }
            return panel.url
        case .structure(let name,let sparse):
            return await FormatSavePanel.choose(dialogs: dialogs,generation: ticket,name: name,formats: SaveFormat.structures,memory: .structure,
                preferences: preferences,preferred: sparse ? "nbt" : nil,
                message: sparse ? "This shape leaves gaps; .nbt, .snbt and .mcstructure keep them as untouched space." : "Blocks, block entities and creatures are saved.")
        case .model(let name,let virtual):
            return await FormatSavePanel.choose(dialogs: dialogs,generation: ticket,name: name,formats: SaveFormat.models,memory: .model,
                preferences: preferences,message: virtual ? "Saves the virtual structure as a 3D model." : "Saves how the selected blocks look. Minecraft data such as chest contents stays in structure formats.")
        }
    }
}
