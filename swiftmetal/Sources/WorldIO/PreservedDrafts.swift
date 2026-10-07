import Foundation

struct PreservedDraft: Identifiable, Sendable {
    let file: URL
    let date: Date
    let actions: Int
    var id: URL { file }
}

enum PreservedDrafts {
    static func list(for draft: any HistoryStore) -> [PreservedDraft] {
        let directory = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
        let key = draft.file.deletingPathExtension().lastPathComponent+"-"
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(key) && ["json","sqlite"].contains($0.pathExtension) && !$0.lastPathComponent.hasSuffix(".save.json") && !$0.lastPathComponent.hasSuffix(".legacy.json") }
            .compactMap { file -> PreservedDraft? in
                guard let archive = try? load(file),(0...archive.commands.count).contains(archive.cursor),
                      archive.savedCursor.map({ (0...archive.commands.count).contains($0) }) != false,
                      archive.cursor != (archive.savedCursor ?? (archive.savedDigest == nil ? 0 : -1)) else { return nil }
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return PreservedDraft(file: file,date: date,actions: max(1,abs(archive.cursor-(archive.savedCursor ?? 0))))
            }
            .sorted { $0.date > $1.date }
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

