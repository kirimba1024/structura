import Foundation
import CryptoKit
import Darwin

struct DocumentDraft: HistoryStore {
    static let byteLimit = HistoryLimits.bytes
    let file: URL

    init(world: URL,directory: URL,view: String = "") {
        let key = SHA256.hash(data: Data((world.standardizedFileURL.path+view).utf8)).map { String(format: "%02x",$0) }.joined()
        file = directory.appendingPathComponent(key+".json")
    }

    init(file: URL) { self.file = file }

    static func view(region: String?,paletteIndex: Int) -> String {
        region.map { "\nregion:"+$0 } ?? (paletteIndex == 0 ? "" : "\npalette:\(paletteIndex)")
    }

    func read() throws -> DraftSnapshot? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= Self.byteLimit else { throw WorldError.invalid("The editing draft exceeds its supported size") }
        let data = try Data(contentsOf: file)
        guard data.count <= Self.byteLimit else { throw WorldError.invalid("The editing draft exceeds its supported size") }
        return try DraftSnapshot(archive: JSONDecoder().decode(DocumentArchive.self,from: data),digest: Data(SHA256.hash(data: data)))
    }

    func encode(_ archive: DocumentArchive) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(archive)
        guard data.count <= Self.byteLimit else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        return data
    }

    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data {
        try write(encode(archive),replacing: expected)
    }

    func write(_ data: Data,replacing expected: Data?) throws -> Data {
        guard data.count <= Self.byteLimit else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        let descriptor = open(file.appendingPathExtension("lock").path,O_CREAT|O_RDWR,0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to lock the editing draft; no blocks were changed") }
        defer { close(descriptor) }
        guard flock(descriptor,LOCK_EX|LOCK_NB) == 0 else { throw WorldError.invalid("Another window is saving this draft; no blocks were changed") }
        guard try DurableFile.digest(file) == expected else { throw WorldError.invalid("Another window changed this draft. Reopen the world before editing") }
        try DurableFile.write(data,to: file)
        return Data(SHA256.hash(data: data))
    }

    func preserve() throws -> String? {
        try HistoryFiles.preserve(file)
    }
}
