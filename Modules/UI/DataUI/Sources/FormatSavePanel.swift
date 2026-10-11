import PixelUI
import Meshing
import AppKit
import UniformTypeIdentifiers

package struct SaveFormat: Sendable {
    package let title: String
    package let fileExtension: String

    package static let structures = [
        SaveFormat(title: "Sponge schematic (.schem)",fileExtension: "schem"),
        SaveFormat(title: "Structure block (.nbt)",fileExtension: "nbt"),
        SaveFormat(title: "Litematica (.litematic)",fileExtension: "litematic"),
        SaveFormat(title: "Bedrock structure (.mcstructure)",fileExtension: "mcstructure"),
        SaveFormat(title: "SNBT text (.snbt)",fileExtension: "snbt"),
        SaveFormat(title: "MCEdit legacy (.schematic)",fileExtension: "schematic")
    ]
    package static let models = [
        SaveFormat(title: "USDZ for Quick Look (.usdz)",fileExtension: "usdz"),
        SaveFormat(title: "OBJ with textures (.obj)",fileExtension: "obj"),
        SaveFormat(title: "glTF binary (.glb)",fileExtension: "glb"),
        SaveFormat(title: "STL shape only (.stl)",fileExtension: "stl"),
        SaveFormat(title: "MagicaVoxel cubes (.vox)",fileExtension: "vox")
    ]
    package init(title: String, fileExtension: String) {
        self.title = title
        self.fileExtension = fileExtension
    }
}

@MainActor  package final class FormatSavePanel: NSObject {
    private let panel = NSSavePanel()
    private let formats: [SaveFormat]
    private let popup = NSPopUpButton(frame: .zero,pullsDown: false)
    private let memory: ExportKind
    private let preferences: (any ToolPreferences)?

    package static func begin(dialogs: (any DialogPresenter)?,name: String,formats: [SaveFormat],memory: ExportKind,preferences: (any ToolPreferences)?,preferred: String? = nil,message: String,completion: @escaping @MainActor (URL) -> Void) {
        guard let dialogs else { return }
        let chooser = FormatSavePanel(name: name,formats: formats,memory: memory,preferences: preferences,preferred: preferred,message: message)
        let ticket = dialogs.generation
        Task {
            guard dialogs.generation == ticket else { return }
            await chooser.run(dialogs: dialogs,completion: completion)
        }
    }

    private init(name: String,formats: [SaveFormat],memory: ExportKind,preferences: (any ToolPreferences)?,preferred: String?,message: String) {
        self.formats = formats; self.memory = memory; self.preferences = preferences
        super.init()
        let remembered = preferred ?? preferences?.exportFormat(memory)
        let chosen = formats.firstIndex { $0.fileExtension == remembered } ?? 0
        popup.addItems(withTitles: formats.map(\.title))
        popup.selectItem(at: chosen)
        popup.target = self; popup.action = #selector(formatChanged)
        let row = NSStackView(views: [NSTextField(labelWithString: "Format:"),popup])
        row.orientation = .horizontal; row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 8,left: 16,bottom: 8,right: 16)
        row.frame.size = row.fittingSize
        panel.accessoryView = row
        panel.message = message
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = name
        apply(formats[chosen])
    }

    @objc private func formatChanged() { apply(formats[popup.indexOfSelectedItem]) }

    private func apply(_ format: SaveFormat) {
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .data]
        let stem = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = stem+"."+format.fileExtension
    }

    private func run(dialogs: any DialogPresenter,completion: @escaping @MainActor (URL) -> Void) async {
        let ticket = dialogs.generation
        guard await dialogs.response(to: panel) == .OK,let file = panel.url,!Task.isCancelled,dialogs.generation == ticket else { return }
        preferences?.rememberExport(formats[popup.indexOfSelectedItem].fileExtension,kind: memory)
        completion(file)
    }
}
