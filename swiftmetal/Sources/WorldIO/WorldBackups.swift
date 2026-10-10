import Foundation
import Synchronization

struct WorldBackup: Identifiable, Sendable {
    struct File: Sendable {
        let path: String
        let before: Data?
        let after: Data?
    }
    let id: String
    let date: Date
    let legacy: Bool
    let document: URL
    let isWorld: Bool
    let draft: any HistoryStore
    let files: [File]
    let copies: URL
    var pages: [String: BackupPages] = [:]

    var root: URL { isWorld ? document : document.deletingLastPathComponent() }
    func copy(of path: String) -> URL { copies.appendingPathComponent(path) }
    var pageDirectory: URL { copies.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("backup-blobs") }
}

struct BackupReview: Sendable {
    let damaged: [String]
    let changed: [String]
    var restorable: Bool { damaged.isEmpty }
}

enum WorldBackups {
    static let recentKept = 10
    static let maintenance = DeferredWork<URL>(name: "Backup cleanup",countLimit: 64,byteLimit: 64)
    private static let access = Mutex(())

    static func schedulePrune(document: URL,isWorld: Bool,draft: any HistoryStore) {
        maintenance.enqueue(draft.file) {
            _ = prune(document: document,isWorld: isWorld,draft: draft)
        }
    }

    static func prune(document: URL,isWorld: Bool,draft: any HistoryStore) -> Int {
        access.withLock { _ in pruneLocked(document: document,isWorld: isWorld,draft: draft) }
    }

    private static func pruneLocked(document: URL,isWorld: Bool,draft: any HistoryStore) -> Int {
        let backups = list(document: document,isWorld: isWorld,draft: draft).filter { !$0.legacy }
        var kept = Set(backups.prefix(recentKept).map(\.id)),earliest: [String: String] = [:]
        for backup in backups.reversed() { for file in backup.files where earliest[file.path] == nil { earliest[file.path] = backup.id } }
        kept.formUnion(earliest.values)
        var removed = 0
        for backup in backups {
            let directory = backup.copies.deletingLastPathComponent()
            if kept.contains(backup.id) { try? FileManager.default.removeItem(at: directory.appendingPathComponent("new")); continue }
            if (try? FileManager.default.removeItem(at: directory)) != nil { removed += 1 }
        }
        return removed
    }

    static func list(document: URL,isWorld: Bool,draft: any HistoryStore) -> [WorldBackup] {
        let drafts = draft.file.deletingLastPathComponent()
        let native = drafts.appendingPathComponent("Backups").appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent)
        var result = directories(native).compactMap { nativeBackup($0,document: document,isWorld: isWorld,drafts: drafts) }
        if isWorld {
            let root = (try? WorldDirectory(document).root) ?? document.standardizedFileURL
            result += directories(root.appendingPathComponent(".structura/backups")).compactMap { legacyBackup($0,world: root,drafts: drafts) }
        }
        return result.sorted { $0.date > $1.date }
    }

    static func review(_ backup: WorldBackup) throws -> BackupReview {
        var damaged: [String] = [],changed: [String] = []
        for file in backup.files {
            if let before = file.before {
                let actual = backup.pages[file.path].map { try? $0.read(at: backup.pageDirectory) } ?? (try? DurableFile.digest(backup.copy(of: file.path)))
                if actual != before { damaged.append(file.path) }
            }
            if try DurableFile.digest(backup.root.appendingPathComponent(file.path)) != file.after { changed.append(file.path) }
        }
        return BackupReview(damaged: damaged,changed: changed)
    }

    static func restore(_ backup: WorldBackup) throws -> Int {
        try access.withLock { _ in try restoreLocked(backup) }
    }

    private static func restoreLocked(_ backup: WorldBackup) throws -> Int {
        try FileTransaction.recover(document: backup.document,isWorld: backup.isWorld,draft: backup.draft)
        let lease = try SaveLease(document: backup.document,isWorld: backup.isWorld)
        defer { lease.release() }
        var transaction = try FileTransaction(document: backup.document,isWorld: backup.isWorld,draft: backup.draft,paths: backup.files.map(\.path),lease: lease)
        do {
            for file in backup.files {
                guard let before = file.before else { try transaction.remove(file.path); continue }
                let source = backup.copy(of: file.path),staged = transaction.staging.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(),withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: staged.path) { try FileManager.default.removeItem(at: staged) }
                if let pages = backup.pages[file.path] {
                    guard try pages.read(at: backup.pageDirectory,to: staged) == before else { throw WorldError.invalid("Backup file \(file.path) no longer matches its recorded hash; nothing was restored") }
                } else {
                    guard try DurableFile.digest(source) == before else { throw WorldError.invalid("Backup file \(file.path) no longer matches its recorded hash; nothing was restored") }
                    try FileManager.default.copyItem(at: source,to: staged)
                }
            }
            try transaction.seal()
        } catch {
            try? FileManager.default.removeItem(at: transaction.directory)
            try? FileManager.default.removeItem(at: transaction.journalFile)
            throw error
        }
        do { try transaction.install() }
        catch { try transaction.rollback(); throw error }
        try transaction.finish()
        _ = pruneLocked(document: backup.document,isWorld: backup.isWorld,draft: backup.draft)
        return backup.files.count
    }

    private static func directories(_ parent: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: parent,includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func nativeBackup(_ directory: URL,document: URL,isWorld: Bool,drafts: URL) -> WorldBackup? {
        let manifest = directory.appendingPathComponent("manifest.json")
        guard let size = try? manifest.resourceValues(forKeys: [.fileSizeKey]).fileSize,size <= 4 << 20,
              let data = try? Data(contentsOf: manifest),data.count <= 4 << 20,let journal = try? JSONDecoder().decode(SaveJournal.self,from: data),journal.finished,
              (try? journal.validate(document: document,isWorld: isWorld,backups: drafts.appendingPathComponent("Backups"),directory: directory)) != nil,
              let date = try? manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
        let key = directory.deletingLastPathComponent().lastPathComponent
        let name = journal.draftFile ?? key+".json"
        guard [key+".json",key+".sqlite"].contains(name) else { return nil }
        let file = drafts.appendingPathComponent(name)
        let draft: any HistoryStore = name.hasSuffix(".sqlite") ? JournalHistory(file: file) : DocumentDraft(file: file)
        return WorldBackup(id: directory.path,date: date,legacy: false,document: URL(fileURLWithPath: journal.document),isWorld: journal.isWorld,draft: draft,
                           files: journal.entries.map { WorldBackup.File(path: $0.path,before: $0.before,after: $0.after) },copies: directory.appendingPathComponent("old"))
    }

    private static func legacyBackup(_ directory: URL,world: URL,drafts: URL) -> WorldBackup? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),data.count <= 4 << 20,
              let fields = try? JSONDecoder().decode(PythonBackupManifest.self,from: data),[2,3].contains(fields.schema_version),
              ["save","restore"].contains(fields.kind),fields.phase == "complete" else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "UTC"); formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        guard let date = formatter.date(from: String(directory.lastPathComponent.prefix(15))) else { return nil }
        let paths = Set(fields.files.keys).union(fields.after.keys).sorted()
        let hashes = fields.files.values.compactMap { $0 }+fields.after.values.compactMap { $0 }
        let pages = fields.chunks ?? [:]
        let validPages = pages.allSatisfy { path,record in
            guard fields.schema_version == 3,(fields.files[path] ?? nil) != nil else { return false }
            do { try record.validate(); return true } catch { return false }
        }
        guard !paths.isEmpty,paths.count <= 4096,
              paths.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("/") && !$0.split(separator: "/",omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) }),
              hashes.allSatisfy({ hex($0) != nil }),
              validPages else { return nil }
        let files = paths.map { WorldBackup.File(path: $0,before: (fields.files[$0] ?? nil).flatMap(hex),after: (fields.after[$0] ?? nil).flatMap(hex)) }
        return WorldBackup(id: directory.path,date: date,legacy: true,document: world,isWorld: true,draft: DocumentDraft(world: world,directory: drafts),files: files,copies: directory,pages: pages)
    }

    private static func hex(_ text: String) -> Data? {
        guard text.count == 64 else { return nil }
        var bytes: [UInt8] = [],index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index,offsetBy: 2)
            guard let byte = UInt8(text[index..<next],radix: 16) else { return nil }
            bytes.append(byte); index = next
        }
        return Data(bytes)
    }
}
