import AppKit
import Formats
import PixelUI
import UniformTypeIdentifiers

package struct SaveFormat: Sendable {
    package let title: String
    package let fileExtension: String

    package static let structures = [
        SaveFormat(.schem, title: "Sponge schematic"),
        SaveFormat(.nbt, title: "Structure block"),
        SaveFormat(.litematic, title: "Litematica"),
        SaveFormat(.mcstructure, title: "Bedrock structure"),
        SaveFormat(.snbt, title: "SNBT text"),
        SaveFormat(.schematic, title: "MCEdit legacy"),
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

    private init(_ format: StructureFileFormat, title: String) {
        self.title = title + " (." + format.rawValue + ")"
        fileExtension = format.rawValue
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
        let name = panel.nameFieldStringValue
        let suffix = (name as NSString).pathExtension.lowercased()
        let stem = formats.contains(where: { $0.fileExtension == suffix }) ? (name as NSString).deletingPathExtension : name
        panel.nameFieldStringValue = stem + "." + format.fileExtension
    }

    private func run(dialogs: any DialogPresenter, generation: UInt64) async -> URL? {
        guard await dialogs.response(to: panel) == .OK, let file = panel.url, !Task.isCancelled, dialogs.generation == generation else { return nil }
        remember(formats[popup.indexOfSelectedItem].fileExtension)
        return file
    }
}
