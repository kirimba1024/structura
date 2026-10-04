import AppKit
import UniformTypeIdentifiers

struct SaveFormat: Sendable {
    let title: String
    let fileExtension: String

    static let structures = [
        SaveFormat(title: "Sponge schematic (.schem)",fileExtension: "schem"),
        SaveFormat(title: "Structure block (.nbt)",fileExtension: "nbt"),
        SaveFormat(title: "Litematica (.litematic)",fileExtension: "litematic"),
        SaveFormat(title: "Bedrock structure (.mcstructure)",fileExtension: "mcstructure"),
        SaveFormat(title: "SNBT text (.snbt)",fileExtension: "snbt"),
        SaveFormat(title: "MCEdit legacy (.schematic)",fileExtension: "schematic")
    ]
    static let models = [
        SaveFormat(title: "USDZ for Quick Look (.usdz)",fileExtension: "usdz"),
        SaveFormat(title: "OBJ with textures (.obj)",fileExtension: "obj"),
        SaveFormat(title: "glTF binary (.glb)",fileExtension: "glb"),
        SaveFormat(title: "STL shape only (.stl)",fileExtension: "stl"),
        SaveFormat(title: "MagicaVoxel cubes (.vox)",fileExtension: "vox")
    ]
}

@MainActor final class FormatSavePanel: NSObject {
    private let panel = NSSavePanel()
    private let formats: [SaveFormat]
    private let popup = NSPopUpButton(frame: .zero,pullsDown: false)
    private let memory: WorkspacePreferences.ExportKind
    private let preferences: WorkspacePreferences

    static func begin(name: String,formats: [SaveFormat],memory: WorkspacePreferences.ExportKind,preferences: WorkspacePreferences,preferred: String? = nil,message: String,completion: @escaping @MainActor (URL) -> Void) {
        FormatSavePanel(name: name,formats: formats,memory: memory,preferences: preferences,preferred: preferred,message: message).run(completion)
    }

    private init(name: String,formats: [SaveFormat],memory: WorkspacePreferences.ExportKind,preferences: WorkspacePreferences,preferred: String?,message: String) {
        self.formats = formats; self.memory = memory; self.preferences = preferences
        super.init()
        let remembered = preferred ?? preferences.exportFormat(memory)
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

    private func run(_ completion: @escaping @MainActor (URL) -> Void) {
        panel.begin { response in
            guard response == .OK,let file = self.panel.url else { return }
            self.preferences.rememberExport(self.formats[self.popup.indexOfSelectedItem].fileExtension,kind: self.memory)
            completion(file)
        }
    }
}
