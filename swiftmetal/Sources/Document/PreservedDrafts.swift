import Foundation

struct PreservedDraft: Identifiable, Sendable {
    let file: URL
    let date: Date
    let actions: Int
    var id: URL { file }
}

enum PreservedDrafts {
    static func list(for draft: DocumentDraft) -> [PreservedDraft] {
        let directory = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
        let key = draft.file.deletingPathExtension().lastPathComponent+"-"
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(key) && $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix(".save.json") }
            .compactMap { file -> PreservedDraft? in
                guard let archive = try? load(file),archive.cursor > 0 else { return nil }
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return PreservedDraft(file: file,date: date,actions: archive.cursor)
            }
            .sorted { $0.date > $1.date }
    }

    static func load(_ file: URL) throws -> DocumentArchive {
        let data = try Data(contentsOf: file)
        guard data.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("The preserved draft exceeds its supported size") }
        return try JSONDecoder().decode(DocumentArchive.self,from: data)
    }

    static func markRecovered(_ file: URL) throws {
        try FileManager.default.moveItem(at: file,to: file.deletingPathExtension().appendingPathExtension("recovered"))
    }
}

extension WorldDocument {
    func recoveryEdits(from preserved: DocumentArchive) async throws -> [RegionEdit] {
        var saved = preserved
        let view = try Self.rebuild(&saved,world: archive.world,initialBounds: initialBounds)
        var rebased = view
        try rebased.setBaselines([:])
        var edits: [RegionEdit] = []
        for address in Set(view.pages.keys).union(view.entities.keys).sorted() {
            guard let current = try await column(address) else {
                throw WorldError.invalid("Chunk \(address.x), \(address.z) is unavailable now; nothing was recovered")
            }
            let desired = rebased.column(current)
            let creatures = view.entities[address] != nil
            let pages = Set(view.pages[address]?.keys ?? [:].keys)
            let levels = creatures ? pages.union(current.sections.keys) : pages
            guard let low = levels.min(),let high = levels.max() else { continue }
            let box = BlockSelection(BlockPosition(x: address.x*16,y: low*16,z: address.z*16),BlockPosition(x: address.x*16+15,y: high*16+15,z: address.z*16+15))
            var clipboard = try BlockClipboard.capture(box,columns: [address: desired])
            if !creatures { clipboard.entities = nil }
            edits.append(RegionEdit(selection: box,state: BlockFill.air,clipboard: clipboard,includeAir: true,removeEntities: creatures,preserveEntityIDs: true))
        }
        guard !edits.isEmpty else { throw WorldError.invalid("The preserved draft has no edits to recover") }
        return edits
    }
}
