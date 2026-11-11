import Darwin
import Foundation
import WorldModel

enum FileInput {
    static func open(_ file: URL) throws -> (handle: FileHandle, size: Int64) {
        let descriptor = Darwin.open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT {
                var info = stat()
                if lstat(file.path, &info) == 0 { throw WorldError.invalid("File target is unavailable: \(file.lastPathComponent)") }
            }
            throw error(file, code: code)
        }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw error(file, code: errno) }
            guard info.st_mode & UInt16(S_IFMT) == UInt16(S_IFREG) else { throw WorldError.invalid("Not a regular file: \(file.lastPathComponent)") }
            return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), info.st_size)
        } catch {
            close(descriptor)
            throw error
        }
    }

    private static func error(_ file: URL, code: Int32) -> CocoaError {
        let kind: CocoaError.Code
        switch code {
        case ENOENT: kind = .fileReadNoSuchFile
        case EACCES, EPERM: kind = .fileReadNoPermission
        default: kind = .fileReadUnknown
        }
        return CocoaError(
            kind,
            userInfo: [
                NSFilePathErrorKey: file.path,
                NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code)),
                NSLocalizedDescriptionKey: "Unable to read \(file.lastPathComponent): \(String(cString: strerror(code)))",
            ])
    }
}
