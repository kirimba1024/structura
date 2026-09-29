import Foundation
import CryptoKit
import Darwin

enum DurableFile {
    static func digest(_ file: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1 << 20),!bytes.isEmpty { hash.update(data: bytes) }
        return Data(hash.finalize())
    }

    static func synchronize(_ file: URL,directory: Bool = false) throws {
        let descriptor = open(file.path,O_RDONLY)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to synchronize \(file.lastPathComponent)") }
        defer { close(descriptor) }
        if fsync(descriptor) != 0 && !directory { throw WorldError.invalid("Unable to synchronize \(file.lastPathComponent)") }
        if !directory { _ = fcntl(descriptor,F_FULLFSYNC) }
    }

    static func write(_ data: Data,to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        try data.write(to: file,options: .atomic)
        try synchronize(file); try synchronize(file.deletingLastPathComponent(),directory: true)
    }

    static func install(_ source: URL,to target: URL) throws {
        let manager = FileManager.default,parent = target.deletingLastPathComponent()
        try manager.createDirectory(at: parent,withIntermediateDirectories: true)
        let temporary = parent.appendingPathComponent(".structura-install-"+UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source,to: temporary)
        try synchronize(temporary)
        guard rename(temporary.path,target.path) == 0 else { throw WorldError.invalid("Unable to replace \(target.lastPathComponent)") }
        try synchronize(parent,directory: true)
    }
}

final class SaveLease: @unchecked Sendable {
    private let descriptors: [Int32]

    init(document: URL,isWorld: Bool) throws {
        let manager = FileManager.default
        let worldRoot = isWorld ? (try? WorldDirectory(document).root) ?? document : document
        let lock = isWorld ? worldRoot.appendingPathComponent(".structura/write.lock") : document.appendingPathExtension("structura-lock")
        try manager.createDirectory(at: lock.deletingLastPathComponent(),withIntermediateDirectories: true)
        let descriptor = open(lock.path,O_CREAT|O_RDWR,0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to lock this document for saving") }
        guard flock(descriptor,LOCK_EX|LOCK_NB) == 0 else { close(descriptor); throw WorldError.invalid("Another window is saving this document") }
        var opened = [descriptor]
        let session = worldRoot.appendingPathComponent("session.lock")
        if isWorld && manager.fileExists(atPath: session.path) {
            let game = open(session.path,O_RDWR)
            guard game >= 0 else { close(descriptor); throw WorldError.invalid("Unable to check the Minecraft session lock") }
            var lock = flock(l_start: 0,l_len: 0,l_pid: 0,l_type: Int16(F_WRLCK),l_whence: Int16(SEEK_SET))
            guard fcntl(game,F_SETLK,&lock) != -1 else { close(game); close(descriptor); throw WorldError.invalid("Close this world in Minecraft before saving") }
            opened.append(game)
        }
        descriptors = opened
    }

    deinit { for descriptor in descriptors { close(descriptor) } }
}

struct RecoveryConflict: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

struct SaveJournal: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let path: String
        let before: Data?
        var after: Data?
    }
    let format: Int
    let document: String
    let root: String
    let isWorld: Bool
    let backup: String
    var entries: [Entry]
    var checkpoint: Data?
    var finished: Bool
}

struct FileTransaction: Sendable {
    let draft: DocumentDraft
    let lease: SaveLease
    var journal: SaveJournal
    private var removals = Set<String>()
    var directory: URL { URL(fileURLWithPath: journal.backup) }
    var staging: URL { directory.appendingPathComponent("new") }
    var old: URL { directory.appendingPathComponent("old") }
    var journalFile: URL { draft.file.appendingPathExtension("save.json") }

    init(document: URL,isWorld: Bool,draft: DocumentDraft,paths: [String],lease: SaveLease) throws {
        self.draft = draft; self.lease = lease
        let document = document.resolvingSymlinksInPath().standardizedFileURL
        let root = isWorld ? document : document.deletingLastPathComponent()
        let backup = draft.file.deletingLastPathComponent().appendingPathComponent("Backups").appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent).appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath().standardizedFileURL
        journal = SaveJournal(format: 1,document: document.path,root: root.path,isWorld: isWorld,backup: backup.path,entries: [],checkpoint: nil,finished: false)
        try FileManager.default.createDirectory(at: staging,withIntermediateDirectories: true)
        for path in Set(paths).sorted() { try add(path) }
    }

    private func target(_ path: String) throws -> URL {
        guard !path.isEmpty,!path.hasPrefix("/"),!path.split(separator: "/").contains(".."),
              journal.isWorld || path == URL(fileURLWithPath: journal.document).lastPathComponent else { throw WorldError.invalid("Invalid save transaction path") }
        let root = URL(fileURLWithPath: journal.root).resolvingSymlinksInPath(),file = root.appendingPathComponent(path)
        guard file.resolvingSymlinksInPath().path == file.standardizedFileURL.path,file.path.hasPrefix(root.path+"/") else { throw WorldError.invalid("Saving through a symbolic link is not supported") }
        return file
    }

    private mutating func add(_ path: String) throws {
        guard !journal.entries.contains(where: { $0.path == path }) else { return }
        let source = try target(path),hash = try DurableFile.digest(source)
        if hash != nil {
            for destination in [old.appendingPathComponent(path),staging.appendingPathComponent(path)] {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.copyItem(at: source,to: destination) }
                try DurableFile.synchronize(destination)
            }
        }
        journal.entries.append(SaveJournal.Entry(path: path,before: hash,after: nil))
    }

    mutating func remove(_ path: String) throws {
        try add(path)
        let staged = staging.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: staged.path) { try FileManager.default.removeItem(at: staged) }
        removals.insert(path)
    }

    mutating func seal() throws {
        guard let files = FileManager.default.enumerator(at: staging,includingPropertiesForKeys: [.isRegularFileKey]) else { throw WorldError.invalid("Unable to inspect staged save") }
        let prefix = staging.resolvingSymlinksInPath().standardizedFileURL.path+"/"
        for case let file as URL in files where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let path = file.resolvingSymlinksInPath().standardizedFileURL.path
            guard path.hasPrefix(prefix) else { throw WorldError.invalid("Staged file escaped the save directory") }
            try add(String(path.dropFirst(prefix.count)))
        }
        for i in journal.entries.indices {
            let entry = journal.entries[i]
            guard try DurableFile.digest(target(entry.path)) == entry.before else { throw WorldError.invalid("The source changed during save preparation") }
            journal.entries[i].after = try DurableFile.digest(staging.appendingPathComponent(entry.path))
            if removals.contains(entry.path) {
                guard journal.entries[i].after == nil else { throw WorldError.invalid("A removed file is still staged") }
                continue
            }
            guard journal.entries[i].after != nil else { throw WorldError.invalid("A staged file is missing") }
            try DurableFile.synchronize(staging.appendingPathComponent(entry.path))
        }
        try persist()
    }

    func install(afterEach: (@Sendable (Int) throws -> Void)? = nil) throws {
        for entry in journal.entries {
            guard try DurableFile.digest(target(entry.path)) == entry.before else { throw WorldError.invalid("The source changed before installation; backup: \(directory.path)") }
        }
        for (i,entry) in journal.entries.enumerated() {
            let destination = try target(entry.path)
            guard try DurableFile.digest(destination) == entry.before else { throw WorldError.invalid("The source changed while installing; backup: \(directory.path)") }
            if entry.after == nil {
                if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
                try DurableFile.synchronize(destination.deletingLastPathComponent(),directory: true)
            } else {
                try DurableFile.install(staging.appendingPathComponent(entry.path),to: destination)
            }
            try afterEach?(i)
        }
    }

    mutating func checkpoint(_ digest: Data) throws { journal.checkpoint = digest; try persist() }

    mutating func finish() throws {
        journal.finished = true
        let data = try JSONEncoder().encode(journal)
        try DurableFile.write(data,to: directory.appendingPathComponent("manifest.json"))
        try DurableFile.write(data,to: journalFile)
        try FileManager.default.removeItem(at: journalFile)
        try DurableFile.synchronize(journalFile.deletingLastPathComponent(),directory: true)
        try? FileManager.default.removeItem(at: staging)
    }

    func rollback() throws {
        for entry in journal.entries {
            let current = try DurableFile.digest(target(entry.path))
            guard current == entry.before || current == entry.after else { throw RecoveryConflict(reason: "Recovery found an external change; backup preserved at \(directory.path)") }
            if let before = entry.before {
                guard try DurableFile.digest(old.appendingPathComponent(entry.path)) == before else { throw RecoveryConflict(reason: "Recovery backup is damaged; original files were retained") }
            }
        }
        for entry in journal.entries.reversed() {
            let destination = try target(entry.path)
            if try DurableFile.digest(destination) == entry.before { continue }
            if let before = entry.before {
                let backup = old.appendingPathComponent(entry.path)
                guard try DurableFile.digest(backup) == before else { throw RecoveryConflict(reason: "Recovery backup is damaged; original files were retained") }
                try DurableFile.install(backup,to: destination)
            }
            else { try FileManager.default.removeItem(at: destination); try DurableFile.synchronize(destination.deletingLastPathComponent(),directory: true) }
        }
        if FileManager.default.fileExists(atPath: journalFile.path) { try FileManager.default.removeItem(at: journalFile) }
        try? FileManager.default.removeItem(at: staging)
    }

    private func persist() throws {
        let data = try JSONEncoder().encode(journal)
        try DurableFile.write(data,to: directory.appendingPathComponent("manifest.json"))
        try DurableFile.write(data,to: journalFile)
    }

    static func recover(document: URL,isWorld: Bool,draft: DocumentDraft) throws {
        let file = draft.file.appendingPathExtension("save.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let data = try Data(contentsOf: file)
        guard data.count <= 4 << 20 else { throw WorldError.invalid("Invalid recovery journal") }
        let journal = try JSONDecoder().decode(SaveJournal.self,from: data)
        let document = document.resolvingSymlinksInPath().standardizedFileURL
        let root = isWorld ? document : document.deletingLastPathComponent()
        let backups = draft.file.deletingLastPathComponent().appendingPathComponent("Backups").resolvingSymlinksInPath().path+"/"
        guard journal.format == 1,journal.document == document.path,journal.root == root.path,journal.isWorld == isWorld,
              URL(fileURLWithPath: journal.backup).resolvingSymlinksInPath().path.hasPrefix(backups),journal.entries.count <= 4096 else { throw WorldError.invalid("Recovery journal does not belong to this document") }
        let lease = try SaveLease(document: document,isWorld: isWorld)
        var transaction = Self(draft: draft,lease: lease,journal: journal)
        let checkpointed = try draft.read()?.archive.saveTransaction == transaction.directory.lastPathComponent
        let matchesDigest = try DurableFile.digest(draft.file) == journal.checkpoint
        if journal.finished || checkpointed || (journal.checkpoint != nil && matchesDigest) {
            for entry in journal.entries {
                guard try DurableFile.digest(transaction.target(entry.path)) == entry.after else { throw RecoveryConflict(reason: "Saved files changed before recovery; backup preserved at \(journal.backup)") }
            }
            try transaction.finish()
        } else { try transaction.rollback() }
    }

    static func recoverOrSetAside(document: URL,isWorld: Bool,draft: DocumentDraft) throws -> String? {
        do {
            try recover(document: document,isWorld: isWorld,draft: draft)
            return nil
        } catch let conflict as RecoveryConflict {
            let journal = draft.file.appendingPathExtension("save.json")
            let destination = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
                .appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent+"-"+UUID().uuidString.prefix(8).lowercased()+".save.json")
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: journal,to: destination)
            return "An interrupted save could not be finished because the files changed afterwards (\(conflict.reason)). The document opened as it is now; the journal was kept in Preserved/\(destination.lastPathComponent)."
        }
    }

    private init(draft: DocumentDraft,lease: SaveLease,journal: SaveJournal) { self.draft = draft; self.lease = lease; self.journal = journal }
}
