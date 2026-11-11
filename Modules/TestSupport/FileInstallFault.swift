import Foundation
import Synchronization
import WorldFiles

package final class FileInstallFault: Sendable {
    package struct Failure: Error {}
    private struct State {
        var next = 0
        var fired = false
        var writes: [FileWrite] = []
    }
    private let state = Mutex(State())
    private let index: Int
    private let after: Bool
    package var writes: [FileWrite] { state.withLock { $0.writes } }
    package init(index: Int, after: Bool) {
        self.index = index
        self.after = after
    }

    package func prepared(_ writes: [FileWrite]) {
        state.withLock { value in
            for write in writes where !value.writes.contains(where: { $0.file == write.file }) { value.writes.append(write) }
        }
    }

    package func install(_ write: FileWrite) throws {
        prepared([write])
        let fails = state.withLock { value in
            defer { value.next += 1 }
            guard value.next == index, !value.fired else { return false }
            value.fired = true
            return true
        }
        if fails, !after { throw Failure() }
        try write.install()
        if fails { throw Failure() }
    }
}
