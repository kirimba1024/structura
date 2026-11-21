import Analysis
import Assets
import Document
import Formats
import Foundation
import Voxel
import WorldModel

package enum EditingFileRequest: Sendable {
    case importStructure
    case structure(name: String, sparse: Bool)
    case model(name: String, virtual: Bool)
}

extension EditingSession {
    package func importStructure(from file: URL? = nil, acceptPlacement: (@MainActor (BlockClipboard) -> Bool)? = nil) {
        guard !busy, !fileBusy, !retired else { return }
        guard let file else {
            let ticket = clipboardTicket
            requestFile({ .importStructure }, current: { self.clipboardTicket == ticket }) { self.importStructure(from: $0, acceptPlacement: acceptPlacement) }
            return
        }
        clipboardWillCopy?()
        let ticket = beginClipboardRead()
        fileAction("Reading structure…", kind: .preparation) {
            let value = try await self.files.runCancellable { check in
                try check()
                return try StructureFormat.read(file)
            }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            guard ticket == self.clipboardTicket else {
                throw WorldError.invalid("The clipboard changed while importing. Its newer contents were kept; import the structure again if needed.")
            }
            guard acceptPlacement?(value) != false else { throw CancellationError() }
            self.showVirtual(value, name: file.deletingPathExtension().lastPathComponent)
            self.clipboardAnchor = value.isEntityOnly ? .zero : BlockPosition(x: value.size.x / 2, y: 0, z: value.size.z / 2)
            self.paste(stamping: true)
            self.clipboardCopied?(value)
            self.statusModel.fileMessage = "Imported \(file.lastPathComponent) · choose a position in the scene"
        }
    }

    package func exportStructure(to file: URL? = nil) {
        guard !busy, !fileBusy, !retired, let clipboard else { return }
        guard let file else {
            let ticket = clipboardTicket
            requestFile(
                { .structure(name: "Clipboard", sparse: clipboard.indices.contains(BlockClipboard.omitted)) },
                current: { self.clipboardTicket == ticket }
            ) { self.exportStructure(to: $0) }
            return
        }
        fileAction("Writing structure…") {
            try await self.files.run { try StructureFormat.write(clipboard, to: file) }
            self.statusModel.fileMessage = "Clipboard exported as \(file.lastPathComponent)"
        }
    }

    package func exportSelection(to file: URL? = nil) {
        guard !busy, !fileBusy, !retired else { return }
        let virtual = virtualStructure
        let request = selectionRequest
        guard virtual != nil || request != nil else { return }
        guard let file else {
            let version = selectionModel.targetVersion
            requestFile(
                {
                    if let virtual {
                        return .structure(name: virtual.name, sparse: virtual.value.indices.contains(BlockClipboard.omitted))
                    }
                    await self.selectionModel.information.wait()
                    return .structure(name: self.selectionFileName, sparse: request?.shape != .box || request?.cells != nil)
                },
                current: { self.virtualStructure?.id == virtual?.id && (virtual != nil || self.selectionModel.targetVersion == version) }
            ) { self.exportSelection(to: $0) }
            return
        }
        fileAction("Writing structure…") {
            let value: BlockClipboard
            if let virtual {
                value = virtual.value
            } else if let request {
                value = try await self.document.readSelection(request).value
            } else {
                throw CancellationError()
            }
            try await self.files.run { try StructureFormat.write(value, to: file) }
            self.statusModel.fileMessage = "\(virtual == nil ? "Selection" : "Virtual structure") exported as \(file.lastPathComponent)"
        }
    }

    package func exportModel(to file: URL? = nil) {
        guard !busy, !fileBusy, !retired else { return }
        guard let materials = exportMaterials else {
            statusModel.fileMessage = "3D export needs Minecraft textures; choose a client in Resources"
            return
        }
        let virtual = virtualStructure
        let request = selectionRequest
        guard virtual != nil || request != nil else { return }
        guard let file else {
            let version = selectionModel.targetVersion
            let ticket = clipboardTicket
            requestFile(
                {
                    if virtual == nil { await self.selectionModel.information.wait() }
                    return .model(name: self.selectionFileName, virtual: virtual != nil)
                },
                current: {
                    self.virtualStructure?.id == virtual?.id && (virtual != nil ? self.clipboardTicket == ticket : self.selectionModel.targetVersion == version)
                }
            ) { self.exportModel(to: $0) }
            return
        }
        fileAction(virtual == nil ? "Exporting 3D model…" : "Exporting virtual model…") {
            let value: BlockClipboard
            if let virtual {
                value = virtual.value
            } else if let request {
                value = try await self.document.readSelection(request).value
            } else {
                throw CancellationError()
            }
            let result = try await self.files.run { try ModelExport.write(value, materials: materials, to: file, strict: false, replacing: true) }
            self.statusModel.fileMessage = (["Exported \(file.lastPathComponent)"] + result.warnings).joined(separator: " · ")
        }
    }

    private func requestFile(
        _ prepare: @escaping @MainActor () async -> EditingFileRequest, current: @escaping @MainActor () -> Bool, receive: @escaping @MainActor (URL) -> Void
    ) {
        fileSelection.start { [self] ticket in
            guard fileSelection.accepts(ticket), !retired, !busy, !fileBusy else { return }
            let request = await prepare()
            guard fileSelection.accepts(ticket), !retired, !busy, !fileBusy, current() else { return }
            guard let file = await chooseFile(request), fileSelection.accepts(ticket), !retired, !busy, !fileBusy else { return }
            guard current() else {
                statusModel.fileMessage = "The source changed while choosing a file. Choose Import or Export again."
                return
            }
            receive(file)
        }
    }
}
