import Darwin
import Foundation
import WorldModel

package enum IOLimits {
    package static let structureBytes = 64 << 20
}

package enum BoundedFile {
    package static func map(_ file: URL, limit: Int, reason: String) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw WorldError.invalid("Invalid file read limit") }
        let (handle, size, _) = try FileInput.open(file)
        defer { try? handle.close() }
        guard size >= 0, size <= Int64(limit) else { throw WorldError.invalid(reason) }
        guard size > 0 else { return Data() }
        guard let bytes = mmap(nil, Int(size), PROT_READ, MAP_PRIVATE, handle.fileDescriptor, 0), bytes != MAP_FAILED else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return Data(bytesNoCopy: bytes, count: Int(size), deallocator: .unmap)
    }

    package static func read(
        _ file: URL, limit: Int, reason: String,
        check: () throws -> Void = {}
    ) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw WorldError.invalid("Invalid file read limit") }
        try check()
        let (handle, size, _) = try FileInput.open(file)
        defer { try? handle.close() }
        guard size <= Int64(limit) else { throw WorldError.invalid(reason) }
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
