import DataEditing
import Diagnostics
import Formats
import Foundation
import Minecraft
import WorldFiles
import WorldModel

extension EditingSession {
    package func upgradeClipboard() {
        guard let clipboard else { return }
        if let restriction = JavaTranslation.upgradeRestriction(clipboard) {
            statusModel.fileMessage = restriction
            return
        }
        clipboardWillCopy?()
        let ticket = clipboardTicket
        let origin = clipboardOrigin
        let anchor = clipboardAnchor
        let options = pasteOptions
        fileAction("Upgrading clipboard to Java \(MinecraftTarget.name)…", kind: .preparation) {
            let upgraded = try await self.files.runCancellable { check in
                try check()
                return try JavaTranslation.upgrade(clipboard)
            }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            guard self.clipboardTicket == ticket else {
                throw WorldError.invalid("The clipboard changed while upgrading. Its newer contents were kept; use Upgrade again if needed.")
            }
            self.retainClipboard(upgraded.value, origin: origin)
            self.clipboardAnchor = anchor
            self.pasteOptions = options
            self.clipboardCopied?(upgraded.value)
            self.statusModel.fileMessage = "Clipboard upgraded to Java \(MinecraftTarget.name)"
        }
    }

    package func refreshFragments(at directory: URL = FragmentLibrary.directory, legacy: URL = FragmentLibrary.legacyDirectory) {
        fileAction("Reading fragments…", kind: .preparation) {
            let catalog = try await self.files.runCancellable { check in try FragmentLibrary.catalog(at: directory, legacy: legacy, check: check) }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            self.installFragments(catalog, message: "\(catalog.items.count) saved fragments, including compatible legacy fragments")
        }
    }

    package func saveFragment() {
        guard let clipboard else { return }
        let record = FragmentRecord(
            name: fragmentName, tags: fragmentTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }, anchor: clipboardAnchor,
            clipboard: clipboard)
        fileAction("Saving fragment…") {
            _ = try await self.files.run { try FragmentLibrary.save(record) }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            let catalog = try await self.files.runCancellable { check in try FragmentLibrary.catalog(check: check) }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            self.installFragments(catalog, message: "Fragment saved with its entities, inventory and anchor")
        }
    }

    package func loadFragment(_ item: FragmentItem) {
        clipboardWillCopy?()
        let ticket = clipboardTicket
        fileAction("Loading fragment…", kind: .preparation) {
            let record = try await self.files.runCancellable { check in
                try check()
                return try FragmentLibrary.load(item)
            }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            guard self.clipboardTicket == ticket else {
                throw WorldError.invalid("The clipboard changed while loading the fragment. Its newer contents were kept; load the fragment again if needed.")
            }
            self.retainClipboard(record.clipboard)
            self.clipboardAnchor = record.anchor
            self.clipboardCopied?(record.clipboard)
            self.statusModel.fileMessage = "Fragment loaded; select its anchor destination, then Paste"
        }
    }

    private func installFragments(_ catalog: FileCatalog<FragmentItem>, message: String) {
        fragments = catalog.items
        statusModel.fileMessage = message
        if !catalog.issues.isEmpty { statusModel.fileMessage += " · \(catalog.issues.count) unreadable files" }
        for issue in catalog.issues { issues?.report("Unable to read fragment: " + issue.file.path + ": " + issue.message) }
    }
}
