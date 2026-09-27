import Foundation
import CryptoKit
import Darwin

enum WorldExport {
    static func saveCopy(world: URL,to destination: URL,view: DocumentView,sources: [ColumnAddress: Data]) throws {
        let manager = FileManager.default, source = world.resolvingSymlinksInPath().standardizedFileURL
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
        let before = try manifest(source), reader = AnvilReader(world: source)
        var changes: [ColumnAddress: Data] = [:], poiChanges: [ColumnAddress: Data] = [:]
        for address in view.pages.keys.sorted() {
            try Task.checkCancellation()
            guard let input = try reader.source(address) else { throw WorldError.invalid("An edited column disappeared") }
            let entities = try reader.source(address,folder: "entities")
            guard sources[address] == Data(SHA256.hash(data: input.digest+(entities?.digest ?? Data()))) else {
                throw WorldError.invalid("The source world changed at \(address.x), \(address.z); no copy was saved")
            }
            var nbt = NBTReader(try AnvilReader.payload(input)); let root = try nbt.read()
            let column = view.column(try AnvilReader.decode(input,address: address))
            changes[address] = try NBTWriter.encode(AnvilWriter.patch(root,column: column,patches: view.pages[address]!))
            if let poi = try reader.source(address,folder: "poi") {
                var reader = NBTReader(try AnvilReader.payload(poi))
                guard case .compound(var root) = try reader.read() else { throw WorldError.invalid("Invalid point-of-interest data") }
                if case .compound(var sections)? = root["Sections"] {
                    for y in view.pages[address]!.keys {
                        if case .compound(var section)? = sections[String(y)] { section["Valid"] = .byte(0); sections[String(y)] = .compound(section) }
                    }
                    root["Sections"] = .compound(sections)
                }
                poiChanges[address] = try NBTWriter.encode(.compound(root))
            }
        }
        let staging = target.deletingLastPathComponent().appendingPathComponent(".structura-export-"+UUID().uuidString)
        defer { try? manager.removeItem(at: staging) }
        try manager.copyItem(at: source,to: staging)
        try Task.checkCancellation()
        guard try manifest(source) == before else { throw WorldError.invalid("The world changed while being copied; retry after closing Minecraft") }
        try AnvilWriter.write(changes,to: staging.appendingPathComponent("region"))
        try AnvilWriter.write(poiChanges,to: staging.appendingPathComponent("poi"))
        let copied = AnvilReader(world: staging)
        for address in changes.keys {
            guard let column = try copied.read(address),let expected = view.pages[address] else { throw WorldError.invalid("Export verification failed") }
            for (y,patch) in expected where column.sections[y] != patch.page { throw WorldError.invalid("Exported blocks differ from the accepted edit") }
        }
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
