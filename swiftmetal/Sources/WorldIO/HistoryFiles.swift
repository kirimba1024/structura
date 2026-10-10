import Foundation
import Darwin

final class HistoryFileLease {
    private var descriptor: Int32

    init(_ file: URL) throws {
        try DurableFile.createDirectory(file.deletingLastPathComponent())
        descriptor = open(file.appendingPathExtension("lock").path,O_CREAT|O_RDWR,0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to lock undo history") }
        guard flock(descriptor,LOCK_EX|LOCK_NB) == 0 else {
            close(descriptor); descriptor = -1
            throw WorldError.invalid("Another window is saving this draft; no blocks were changed")
        }
    }

    deinit { release() }

    func release() {
        guard descriptor >= 0 else { return }
        close(descriptor); descriptor = -1
    }
}

enum HistoryFiles {
    static func preserve(_ file: URL,kind: String? = nil) throws -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let name = file.deletingPathExtension().lastPathComponent+"-"+formatter.string(from: Date())+"-"+suffix+(kind.map { "."+$0 } ?? "")+"."+file.pathExtension
        let destination = file.deletingLastPathComponent().appendingPathComponent("Preserved").appendingPathComponent(name)
        try DurableFile.createDirectory(destination.deletingLastPathComponent())
        try FileManager.default.moveItem(at: file,to: destination)
        try DurableFile.synchronize(destination.deletingLastPathComponent(),directory: true)
        try DurableFile.synchronize(file.deletingLastPathComponent(),directory: true)
        return name
    }
}
