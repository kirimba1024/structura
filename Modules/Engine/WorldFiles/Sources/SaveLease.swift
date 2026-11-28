import CryptoKit
import Darwin
import FileIO
import Foundation
import Synchronization
import WorldModel

package final class SaveLease: Sendable {
    private let handles: Mutex<[FileHandle]>

    package init(document: URL, isWorld: Bool, lockRoot: URL? = nil) throws {
        let manager = FileManager.default
        let worldRoot = isWorld ? lockRoot ?? (try? WorldDirectory(document).root) ?? document : document
        let key = SHA256.hash(data: Data(worldRoot.resolvingSymlinksInPath().standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let lock = manager.temporaryDirectory.appendingPathComponent("Structura-save-locks").appendingPathComponent(key + ".lock")
        try manager.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to lock this document for saving") }
        var opened = [FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)]
        do {
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                throw WorldError.invalid("Another window is saving this document")
            }
            if isWorld, let game = try Self.sessionFile(worldRoot.appendingPathComponent("session.lock")) {
                opened.append(game)
                var lock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
                guard fcntl(game.fileDescriptor, F_SETLK, &lock) != -1 else {
                    let code = errno
                    if code == EACCES || code == EAGAIN { throw WorldError.invalid("Close this world in Minecraft before saving") }
                    throw WorldError.invalid("Unable to check the Minecraft session lock: " + String(cString: strerror(code)))
                }
            }
            handles = Mutex(opened)
        } catch {
            for handle in opened.reversed() { try? handle.close() }
            throw error
        }
    }

    package func release() {
        handles.withLock { values in
            for handle in values.reversed() { try? handle.close() }
            values.removeAll()
        }
    }

    deinit { release() }

    private static func sessionFile(_ file: URL) throws -> FileHandle? {
        do { return try FileInput.open(file, access: .readWrite).handle } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch { throw WorldError.invalid("Unable to check the Minecraft session lock: " + error.localizedDescription) }
    }
}
