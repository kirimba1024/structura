import AppKit
import PixelUI
import UniformTypeIdentifiers

package struct SaveFormat: Sendable {
    package let title: String
    package let fileExtension: String

    package static let structures = [
        SaveFormat(title: "Sponge schematic (.schem)", fileExtension: "schem"),
        SaveFormat(title: "Structure block (.nbt)", fileExtension: "nbt"),
        SaveFormat(title: "Litematica (.litematic)", fileExtension: "litematic"),
        SaveFormat(title: "Bedrock structure (.mcstructure)", fileExtension: "mcstructure"),
        SaveFormat(title: "SNBT text (.snbt)", fileExtension: "snbt"),
        SaveFormat(title: "MCEdit legacy (.schematic)", fileExtension: "schematic"),
    ]
    package static let models = [
        SaveFormat(title: "USDZ for Quick Look (.usdz)", fileExtension: "usdz"),
        SaveFormat(title: "OBJ with textures (.obj)", fileExtension: "obj"),
        SaveFormat(title: "glTF binary (.glb)", fileExtension: "glb"),
        SaveFormat(title: "STL shape only (.stl)", fileExtension: "stl"),
        SaveFormat(title: "MagicaVoxel cubes (.vox)", fileExtension: "vox"),
    ]
    package init(title: String, fileExtension: String) {
        self.title = title
        self.fileExtension = fileExtension
    }
}

@MainActor package final class FormatSavePanel: NSObject {
    private let panel = NSSavePanel()
    private let formats: [SaveFormat]
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let remember: @MainActor (String) -> Void

    package static func choose(
        dialogs: any DialogPresenter, generation: UInt64, name: String, formats: [SaveFormat], preferred: String? = nil, message: String,
        remember: @escaping @MainActor (String) -> Void = { _ in }
    ) async -> URL? {
        guard dialogs.generation == generation, !Task.isCancelled else { return nil }
        let chooser = FormatSavePanel(name: name, formats: formats, preferred: preferred, message: message, remember: remember)
        return await chooser.run(dialogs: dialogs, generation: generation)
    }

    private init(name: String, formats: [SaveFormat], preferred: String?, message: String, remember: @escaping @MainActor (String) -> Void) {
        self.formats = formats
        self.remember = remember
        super.init()
        let chosen = formats.firstIndex { $0.fileExtension == preferred } ?? 0
        popup.addItems(withTitles: formats.map(\.title))
        popup.selectItem(at: chosen)
        popup.target = self
        popup.action = #selector(formatChanged)
        let row = NSStackView(views: [NSTextField(labelWithString: "Format:"), popup])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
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
        panel.nameFieldStringValue = stem + "." + format.fileExtension
    }

    private func run(dialogs: any DialogPresenter, generation: UInt64) async -> URL? {
        guard await dialogs.response(to: panel) == .OK, let file = panel.url, !Task.isCancelled, dialogs.generation == generation else { return nil }
        remember(formats[popup.indexOfSelectedItem].fileExtension)
        return file
    }
}
