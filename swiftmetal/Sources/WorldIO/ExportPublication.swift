import Foundation

enum ExportPublication {
    static func install(_ targets: [URL],from staging: URL,replacing: Bool,afterEach: ((Int) throws -> Void)? = nil) throws {
        let manager = FileManager.default
        let backup = staging.deletingLastPathComponent().appendingPathComponent(".structura-export-backup-"+UUID().uuidString)
        try manager.createDirectory(at: backup,withIntermediateDirectories: false)
        var keepBackup = false
        defer { if !keepBackup { try? manager.removeItem(at: backup) } }
        var installed: [URL] = [],preserved: [URL] = []
        do {
            for (index,target) in targets.enumerated() {
                try Task.checkCancellation()
                if manager.fileExists(atPath: target.path) {
                    guard replacing else { throw WorldError.invalid("\(target.lastPathComponent) already exists; choose a new destination") }
                    try manager.moveItem(at: target,to: backup.appendingPathComponent(target.lastPathComponent))
                    preserved.append(target)
                }
                try manager.moveItem(at: staging.appendingPathComponent(target.lastPathComponent),to: target)
                installed.append(target)
                try afterEach?(index)
            }
            if let parent = targets.first?.deletingLastPathComponent() { try DurableFile.synchronize(parent,directory: true) }
        } catch {
            let failure = error
            do {
                for target in installed.reversed() {
                    try manager.moveItem(at: target,to: staging.appendingPathComponent(target.lastPathComponent))
                }
                for target in preserved.reversed() {
                    try manager.moveItem(at: backup.appendingPathComponent(target.lastPathComponent),to: target)
                }
            } catch {
                keepBackup = true
                throw WorldError.invalid("Export could not be rolled back: \(error.localizedDescription). Previous files are kept in \(backup.path)")
            }
            throw failure
        }
    }
}
