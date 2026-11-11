import CryptoKit
import Darwin
import Foundation
import Synchronization
import Voxel
import WorldModel

package final class SaveLease: Sendable {
    private let descriptors: Mutex<[Int32]>

    package init(document: URL, isWorld: Bool) throws {
        let manager = FileManager.default
        let worldRoot = isWorld ? (try? WorldDirectory(document).root) ?? document : document
        let key = SHA256.hash(data: Data(worldRoot.resolvingSymlinksInPath().standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let lock = manager.temporaryDirectory.appendingPathComponent("Structura-save-locks").appendingPathComponent(key + ".lock")
        try manager.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(lock.path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to lock this document for saving") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw WorldError.invalid("Another window is saving this document")
        }
        var opened = [descriptor]
        let session = worldRoot.appendingPathComponent("session.lock")
        if isWorld && manager.fileExists(atPath: session.path) {
            let game = open(session.path, O_RDWR)
            guard game >= 0 else {
                close(descriptor)
                throw WorldError.invalid("Unable to check the Minecraft session lock")
            }
            var lock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
            guard fcntl(game, F_SETLK, &lock) != -1 else {
                close(game)
                close(descriptor)
                throw WorldError.invalid("Close this world in Minecraft before saving")
            }
            opened.append(game)
        }
        descriptors = Mutex(opened)
    }

    package func release() {
        descriptors.withLock { values in
            for descriptor in values { close(descriptor) }
            values.removeAll()
        }
    }

    deinit { release() }
}
