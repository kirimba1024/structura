import Foundation

struct PreservedDraft: Identifiable, Sendable {
    let file: URL
    let date: Date
    let actions: Int
    var id: URL { file }
}

enum PreservedDrafts {
    static func list(for draft: any HistoryStore) -> [PreservedDraft] { catalog(for: draft).items }

    static func catalog(for draft: any HistoryStore) -> FileCatalog<PreservedDraft> { catalog(for: draft,check: {}) }

    static func catalog(for draft: any HistoryStore,check: () throws -> Void) rethrows -> FileCatalog<PreservedDraft> {
        let directory = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
        let key = draft.file.deletingPathExtension().lastPathComponent+"-"
        let listing = FileCatalog<URL>.directory(directory,keys: [.contentModificationDateKey])
        var catalog = FileCatalog<PreservedDraft>(issues: listing.issues)
        for file in listing.items where file.lastPathComponent.hasPrefix(key) && ["json","sqlite"].contains(file.pathExtension)
            && !file.lastPathComponent.hasSuffix(".save.json") && !file.lastPathComponent.hasSuffix(".legacy.json") {
            try check()
            do {
                let archive = try load(file)
                guard (0...archive.commands.count).contains(archive.cursor),
                      archive.savedCursor.map({ (0...archive.commands.count).contains($0) }) != false else {
                    throw WorldError.invalid("The preserved history has an invalid position")
                }
                guard archive.cursor != (archive.savedCursor ?? (archive.savedDigest == nil ? 0 : -1)) else { continue }
                let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
                catalog.items.append(PreservedDraft(file: file,date: date,actions: max(1,abs(archive.cursor-(archive.savedCursor ?? 0)))))
            } catch { catalog.issues.append(FileReadIssue(file: file,message: error.localizedDescription)) }
        }
        catalog.items.sort { $0.date > $1.date }
        return catalog
    }

    static func load(_ file: URL) throws -> DocumentArchive {
        if file.pathExtension == "sqlite" {
            guard let archive = try JournalHistory(file: file).read()?.archive else { throw WorldError.invalid("The preserved history is empty") }
            return archive
        }
        let data = try Data(contentsOf: file)
        guard data.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("The preserved draft exceeds its supported size") }
        return try JSONDecoder().decode(DocumentArchive.self,from: data)
    }

    static func markRecovered(_ file: URL) throws {
        try FileManager.default.moveItem(at: file,to: file.deletingPathExtension().appendingPathExtension("recovered"))
    }
}
