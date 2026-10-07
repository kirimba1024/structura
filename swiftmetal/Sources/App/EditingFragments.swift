import Foundation

extension EditingSession {
    func upgradeClipboard() {
        guard let clipboard else { return }
        fileAction("Upgrading clipboard to Java 1.21.1…") {
            let upgraded = try await self.files.run { try JavaTranslation.upgrade(clipboard) }
            self.retainClipboard(upgraded.value)
            self.statusModel.fileMessage = "Clipboard upgraded to Java 1.21.1"
        }
    }

    func refreshFragments() {
        fileAction("Reading fragments…") {
            self.fragments = try await self.files.run { try FragmentLibrary.list() }
            self.statusModel.fileMessage = "\(self.fragments.count) saved fragments, including compatible legacy fragments"
        }
    }

    func saveFragment() {
        guard let clipboard else { return }
        let record = FragmentRecord(name: fragmentName,tags: fragmentTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },anchor: clipboardAnchor,clipboard: clipboard)
        fileAction("Saving fragment…") {
            _ = try await self.files.run { try FragmentLibrary.save(record) }
            self.fragments = try await self.files.run { try FragmentLibrary.list() }
            self.statusModel.fileMessage = "Fragment saved with its entities, inventory and anchor"
        }
    }

    func loadFragment(_ item: FragmentItem) {
        fileAction("Loading fragment…") {
            let record = try await self.files.run { try FragmentLibrary.load(item) }
            self.retainClipboard(record.clipboard); self.clipboardAnchor = record.anchor
            self.statusModel.fileMessage = "Fragment loaded; select its anchor destination, then Paste"
        }
    }
}
