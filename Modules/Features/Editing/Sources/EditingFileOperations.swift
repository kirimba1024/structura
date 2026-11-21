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
        let options = pasteOptions
        let changed = "The clipboard changed while importing. Its newer contents were kept; import the structure again if needed."
        var prepared: StampPlacement?
        fileAction("Reading structure…", kind: .preparation) {
            let stamp = try await self.files.runCancellable { check in
                try check()
                let value = try StructureFormat.read(file)
                try check()
                let anchor = value.isEntityOnly ? BlockPosition.zero : BlockPosition(x: value.size.x / 2, y: 0, z: value.size.z / 2)
                let stamp = StampPlacement(
                    clipboard: value, anchor: anchor, predicate: try selectionBlockPredicate(options.filter), includeAir: options.includeAir)
                _ = try stamp.edit(at: .zero - anchor, blocks: !value.isEntityOnly, creatures: true)
                return stamp
            }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            guard ticket == self.clipboardTicket else { throw WorldError.invalid(changed) }
            prepared = stamp
        }
        fileSelection.start { [self] generation in
            await operations.waitForDataChange()
            guard fileSelection.accepts(generation), !retired, !Task.isCancelled, !busy, !fileBusy, let stamp = prepared else { return }
            guard ticket == clipboardTicket else {
                statusModel.fileMessage = changed
                return
            }
            guard acceptPlacement?(stamp.clipboard) != false else {
                statusModel.fileMessage = "File operation cancelled"
                return
            }
            guard !retired else { return }
            showVirtual(stamp.clipboard, name: file.deletingPathExtension().lastPathComponent)
            clipboardAnchor = stamp.anchor
            installStamp(stamp)
            pasteOptions = options
            _ = placement.setContents(blocks: !stamp.clipboard.isEntityOnly, creatures: true)
            clipboardCopied?(stamp.clipboard)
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
