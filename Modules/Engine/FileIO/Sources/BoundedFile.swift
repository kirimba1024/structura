import Foundation
import Darwin
import WorldModel

package enum IOLimits {
    package static let structureBytes = 64 << 20
}

package enum BoundedFile {
    package static func read(_ file: URL, limit: Int, reason: String,
                             check: () throws -> Void = {}) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw WorldError.invalid("Invalid file read limit") }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor,&info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain,code: Int(errno)) }
        guard info.st_size <= Int64(limit) else { throw WorldError.invalid(reason) }
        var result = Data()
        while result.count <= limit {
            try check()
            guard let bytes = try handle.read(upToCount: min(1 << 20, limit + 1 - result.count)), !bytes.isEmpty else { break }
            result.append(bytes)
        }
        guard result.count <= limit else { throw WorldError.invalid(reason) }
        return result
    }
}
