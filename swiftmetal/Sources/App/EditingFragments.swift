import Foundation

extension EditingSession {
    func upgradeClipboard() {
        guard let clipboard else { return }
        if let restriction = JavaTranslation.upgradeRestriction(clipboard) {
            statusModel.fileMessage = restriction
            return
        }
        fileAction("Upgrading clipboard to Java 1.21.1…") {
            let upgraded = try await self.files.run { try JavaTranslation.upgrade(clipboard) }
            self.retainClipboard(upgraded.value)
            self.statusModel.fileMessage = "Clipboard upgraded to Java 1.21.1"
        }
    }

    func refreshFragments() {
        fileAction("Reading fragments…") {
            let catalog = try await self.files.runCancellable { check in try FragmentLibrary.catalog(check: check) }
            self.installFragments(catalog,message: "\(catalog.items.count) saved fragments, including compatible legacy fragments")
        }
    }

    func saveFragment() {
        guard let clipboard else { return }
        let record = FragmentRecord(name: fragmentName,tags: fragmentTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },anchor: clipboardAnchor,clipboard: clipboard)
        fileAction("Saving fragment…") {
            _ = try await self.files.run { try FragmentLibrary.save(record) }
            let catalog = try await self.files.runCancellable { check in try FragmentLibrary.catalog(check: check) }
            self.installFragments(catalog,message: "Fragment saved with its entities, inventory and anchor")
        }
    }

    func loadFragment(_ item: FragmentItem) {
        fileAction("Loading fragment…") {
            let record = try await self.files.run { try FragmentLibrary.load(item) }
            self.retainClipboard(record.clipboard); self.clipboardAnchor = record.anchor
            self.statusModel.fileMessage = "Fragment loaded; select its anchor destination, then Paste"
        }
    }

    private func installFragments(_ catalog: FileCatalog<FragmentItem>,message: String) {
        fragments = catalog.items
        statusModel.fileMessage = message
        if !catalog.issues.isEmpty { statusModel.fileMessage += " · \(catalog.issues.count) unreadable files" }
        for issue in catalog.issues { issues?.report("Unable to read fragment: "+issue.description) }
    }
}
