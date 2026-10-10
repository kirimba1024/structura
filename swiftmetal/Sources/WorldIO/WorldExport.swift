import Foundation
import CryptoKit
import Darwin

enum WorldExport {
    static func saveCopy(world: URL,to destination: URL,view: DocumentView,sources: [ColumnAddress: Data]) throws {
        let manager = FileManager.default,input = world.resolvingSymlinksInPath().standardizedFileURL
        let directory = manager.fileExists(atPath: input.appendingPathComponent("level.dat").path) ? try WorldDirectory(input) : try? WorldDirectory(input)
        let storage = directory?.dimension.storage ?? input,source = directory?.root ?? input
        let target = destination.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(destination.lastPathComponent)
        guard !manager.fileExists(atPath: target.path),target != source,!target.path.hasPrefix(source.path+"/") else {
            throw WorldError.invalid("Choose a new folder outside the source world")
        }
        let lockPath = source.appendingPathComponent("session.lock").path
        let lock = open(lockPath,O_RDWR)
        guard lock >= 0 || !manager.fileExists(atPath: lockPath) else { throw WorldError.invalid("Unable to lock the source world for export") }
        defer { if lock >= 0 { close(lock) } }
        if lock >= 0 {
            var value = flock(l_start: 0,l_len: 0,l_pid: 0,l_type: Int16(F_WRLCK),l_whence: Int16(SEEK_SET))
            guard fcntl(lock,F_SETLK,&value) != -1 else { throw WorldError.invalid("Close this world in Minecraft before saving a copy") }
        }
        let before = try manifest(source)
        let plan = try WorldSavePlan(world: storage,view: view,sources: sources)
        let staging = target.deletingLastPathComponent().appendingPathComponent(".structura-export-"+UUID().uuidString)
        defer { try? manager.removeItem(at: staging) }
        try manager.copyItem(at: source,to: staging)
        try Task.checkCancellation()
        guard try manifest(source) == before else { throw WorldError.invalid("The world changed while being copied; retry after closing Minecraft") }
        let stagedDimension = directory?.relativePath.isEmpty == false ? staging.appendingPathComponent(directory!.relativePath) : staging
        try plan.write(to: stagedDimension)
        try plan.verify(at: stagedDimension)
        try plan.checkSources(storage)
        try Task.checkCancellation()
        guard try manifest(source) == before else { throw WorldError.invalid("The source world changed during export") }
        try manager.moveItem(at: staging,to: target)
    }

    private static func manifest(_ directory: URL) throws -> [String: String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: directory,includingPropertiesForKeys: Array(keys)) else { throw WorldError.invalid("Unable to enumerate the world") }
        var result: [String: String] = [:]
        for case let file as URL in files {
            let value = try file.resourceValues(forKeys: keys)
            guard value.isSymbolicLink != true else { throw WorldError.invalid("World copies with symbolic links are not supported") }
            if value.isRegularFile == true { result[file.path] = "\(value.fileSize ?? -1):\(value.contentModificationDate?.timeIntervalSince1970 ?? -1)" }
        }
        return result
    }
}
