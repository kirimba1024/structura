import CryptoKit
import Darwin
import FileIO
import Formats
import Foundation
import Synchronization
import WorldModel

package struct CollectionEntry: Identifiable, Sendable, Equatable {
    package let id: String
    package let file: URL
    package let bytes: Int
    package let modified: Date?
    package var name: String { file.deletingPathExtension().lastPathComponent }
    package var format: String { file.pathExtension.lowercased() }
    let searchText: String
    let sortName: String

    package init(id: String, file: URL, bytes: Int, modified: Date?) {
        self.id = id
        self.file = file
        self.bytes = bytes
        self.modified = modified
        searchText = Self.fold(id)
        sortName = Self.fold(file.deletingPathExtension().lastPathComponent)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

package enum CollectionReview: String, Codable, CaseIterable, Sendable {
    case unreviewed, good, needsFix
    package var title: String {
        switch self {
        case .unreviewed: "Unreviewed"
        case .good: "Good"
        case .needsFix: "Needs fix"
        }
    }
}

package struct CollectionNote: Codable, Sendable, Equatable {
    package var review: CollectionReview = .unreviewed
    package var inPack = false
    package init(review: CollectionReview = .unreviewed, inPack: Bool = false) {
        self.review = review
        self.inPack = inPack
    }
}

package enum CollectionFilter: String, CaseIterable, Sendable {
    case all, unreviewed, good, needsFix, inPack
    package var title: String {
        switch self {
        case .all: "All reviews"
        case .unreviewed: "Unreviewed"
        case .good: "Good"
        case .needsFix: "Needs fix"
        case .inPack: "In pack"
        }
    }
    func includes(_ note: CollectionNote) -> Bool {
        switch self {
        case .all: true
        case .unreviewed: note.review == .unreviewed
        case .good: note.review == .good
        case .needsFix: note.review == .needsFix
        case .inPack: note.inPack
        }
    }
}

package enum CollectionOrder: String, CaseIterable, Sendable {
    case name, newest, largest
    package var title: String {
        switch self {
        case .name: "Name"
        case .newest: "Modified"
        case .largest: "File size"
        }
    }
}

package struct CollectionListing: Sendable {
    package let root: URL
    package let entries: [CollectionEntry]
    package let issues: [String]
    package let limited: Bool

    package func matching(query: String, filter: CollectionFilter, format: String, order: CollectionOrder, notes: [String: CollectionNote]) -> [CollectionEntry]
    {
        let terms = CollectionEntry.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        return entries.filter { entry in
            (format.isEmpty || entry.format == format) && filter.includes(notes[entry.id] ?? CollectionNote())
                && terms.allSatisfy { entry.searchText.contains($0) }
        }.sorted { a, b in
            if order == .newest, a.modified != b.modified { return (a.modified ?? .distantPast) > (b.modified ?? .distantPast) }
            if order == .largest, a.bytes != b.bytes { return a.bytes > b.bytes }
            return a.sortName == b.sortName ? a.id < b.id : a.sortName < b.sortName
        }
    }
}

package enum StructureCollectionIndex {
    package static let entryLimit = 20_000
    package static let visitLimit = 100_000

    package static func scan(_ folder: URL, check: @Sendable () throws -> Void = {}) throws -> CollectionListing {
        try check()
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw WorldError.invalid("Choose a collection folder") }
        let failures = Mutex<[String]>([])
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard
            let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { file, error in
                    failures.withLock { if $0.count < 100 { $0.append(file.lastPathComponent + ": " + error.localizedDescription) } }
                    return true
                })
        else { throw WorldError.invalid("Unable to read the collection folder") }
        var entries: [CollectionEntry] = []
        var visited = 0
        var limited = false
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let url as URL in walker {
            try check()
            visited += 1
            guard visited <= visitLimit, entries.count < entryLimit else {
                limited = true
                break
            }
            do {
                let values = try url.resourceValues(forKeys: Set(keys))
                if values.isSymbolicLink == true {
                    walker.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true, StructureFormat.extensions.contains(url.pathExtension.lowercased()) else { continue }
                let file = url.standardizedFileURL.resolvingSymlinksInPath()
                guard file.path.hasPrefix(prefix), let bytes = values.fileSize else { throw WorldError.invalid("File metadata is unavailable") }
                entries.append(
                    CollectionEntry(id: String(file.path.dropFirst(prefix.count)), file: file, bytes: bytes, modified: values.contentModificationDate))
            } catch {
                failures.withLock { if $0.count < 100 { $0.append(url.lastPathComponent + ": " + error.localizedDescription) } }
            }
        }
        try check()
        return CollectionListing(root: root, entries: entries, issues: failures.withLock { $0 }, limited: limited)
    }
}

package struct CollectionNotesSnapshot: Sendable {
    package let notes: [String: CollectionNote]
    let digest: Data?
}

package struct CollectionNotesBusy: LocalizedError {
    package var errorDescription: String? { "Collection marks are being saved by another process. Try again when it finishes." }
}

package struct CollectionNotesStore: Sendable {
    package let directory: URL?
    private static let byteLimit = 4 << 20
    private struct Document: Codable {
        let version: Int
        let notes: [String: CollectionNote]
    }
    private final class Memory: Sendable { let values = Mutex<[URL: CollectionNotesSnapshot]>([:]) }
    private let memory = Memory()

    package init(directory: URL?) { self.directory = directory }

    package func location(for root: URL) -> URL? {
        let path = root.standardizedFileURL.resolvingSymlinksInPath().path
        let hash = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(hash + ".json")
    }

    package func load(_ root: URL) throws -> CollectionNotesSnapshot {
        if directory == nil {
            let key = root.standardizedFileURL.resolvingSymlinksInPath()
            return memory.values.withLock { $0[key] ?? CollectionNotesSnapshot(notes: [:], digest: nil) }
        }
        guard let file = location(for: root), let data = try existing(file) else { return CollectionNotesSnapshot(notes: [:], digest: nil) }
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any], Set(raw.keys) == ["version", "notes"],
            let notes = raw["notes"] as? [String: Any]
        else { throw WorldError.invalid("Collection notes contain unsupported fields") }
        for value in notes.values {
            guard let fields = value as? [String: Any], Set(fields.keys) == ["review", "inPack"] else {
                throw WorldError.invalid("Collection notes contain unsupported mark fields")
            }
        }
        let value = try JSONDecoder().decode(Document.self, from: data)
        guard value.version == 1, value.notes.count <= StructureCollectionIndex.entryLimit else {
            throw WorldError.invalid("Collection notes use an unsupported version or exceed their limit")
        }
        return CollectionNotesSnapshot(notes: value.notes, digest: Data(SHA256.hash(data: data)))
    }

    package func save(_ notes: [String: CollectionNote], root: URL, expected: CollectionNotesSnapshot) throws -> CollectionNotesSnapshot {
        guard notes.count <= StructureCollectionIndex.entryLimit else { throw WorldError.invalid("Collection notes exceed their limit") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Document(version: 1, notes: notes))
        guard data.count <= Self.byteLimit else { throw WorldError.invalid("Collection notes exceed 4 MiB") }
        let next = CollectionNotesSnapshot(notes: notes, digest: Data(SHA256.hash(data: data)))
        guard let file = location(for: root) else {
            let key = root.standardizedFileURL.resolvingSymlinksInPath()
            return try memory.values.withLock {
                guard $0[key]?.digest == expected.digest else { throw WorldError.invalid("Temporary collection marks changed. Refresh before editing them.") }
                guard $0[key] != nil || $0.count < 16 else { throw WorldError.invalid("Temporary collection marks are limited to 16 folders.") }
                $0[key] = next
                return next
            }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock = Darwin.open(file.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard lock >= 0 else {
            let code = errno
            if code == EWOULDBLOCK || code == EAGAIN { throw CollectionNotesBusy() }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        defer { _ = Darwin.close(lock) }
        let current = try existing(file).map { Data(SHA256.hash(data: $0)) }
        guard current == expected.digest else {
            throw WorldError.invalid("Collection notes changed outside Structura. Refresh the collection before editing marks.")
        }
        try data.write(to: file, options: .atomic)
        return next
    }

    private func existing(_ file: URL) throws -> Data? {
        do { return try BoundedFile.read(file, limit: Self.byteLimit, reason: "Collection notes exceed 4 MiB") } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
        { return nil }
    }
}
