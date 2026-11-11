import Darwin
import FileIO
import Foundation
import Meshing
import WorldModel

package enum ExportPublication {
    package static func install(_ targets: [URL], from staging: URL, replacing: Bool, afterEach: ((Int) throws -> Void)? = nil) throws {
        let manager = FileManager.default
        for target in targets {
            if !replacing, manager.fileExists(atPath: target.path) {
                throw WorldError.invalid("\(target.lastPathComponent) already exists; choose a new destination")
            }
        }
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let source = staging.appendingPathComponent(target.lastPathComponent)
            let directory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            try DurableFile.synchronize(source, directory: directory)
            if directory, manager.fileExists(atPath: target.path) {
                guard replacing else { throw WorldError.invalid("\(target.lastPathComponent) already exists; choose a new destination") }
                guard renameatx_np(AT_FDCWD, source.path, AT_FDCWD, target.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            } else if replacing {
                guard rename(source.path, target.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            } else {
                try manager.moveItem(at: source, to: target)
            }
            try DurableFile.synchronize(target.deletingLastPathComponent(), directory: true)
            try afterEach?(index)
        }
    }
}
