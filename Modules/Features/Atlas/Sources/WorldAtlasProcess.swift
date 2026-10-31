import AtlasCore
import Darwin
import Foundation
import WorldModel

package enum WorldAtlasProcess {
    private static let gate = Gate()
    package static func waitUntilIdle() async { await gate.waitUntilIdle() }
    package static func clearCache(_ request: WorldAtlasRequest) async throws {
        try request.validate()
        let owner = Control()
        try await withTaskCancellationHandler {
            await gate.acquire(owner)
            defer { owner.finish() }
            guard !owner.cancelled, !Task.isCancelled else { throw CancellationError() }
            let clearing = Task.detached(priority: .utility) { try WorldAtlasCache.clear(root: request.cache, world: request.world) }
            try await withTaskCancellationHandler {
                try await clearing.value
            } onCancel: {
                clearing.cancel()
            }
        } onCancel: {
            owner.cancel()
        }
    }
    package static func events(request: WorldAtlasRequest, executable: URL, control: Control = Control()) -> AsyncThrowingStream<WorldAtlasEvent, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(128)) { continuation in
            let owner = control
            continuation.onTermination = { @Sendable _ in owner.cancel() }
            Task.detached(priority: .utility) {
                await gate.acquire(owner)
                defer { owner.finish() }
                do {
                    guard !owner.cancelled else { throw CancellationError() }
                    try request.validate()
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("structura-atlas-" + request.token.uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    let file = folder.appendingPathComponent("request.json")
                    let encoded = try JSONEncoder().encode(request)
                    guard encoded.count <= 65_536 else { throw WorldError.invalid("The world atlas request exceeds its limit") }
                    try encoded.write(to: file, options: .atomic)
                    let process = Process()
                    let output = Pipe()
                    let errors = Pipe()
                    process.executableURL = executable
                    process.arguments = ["--atlas-worker", file.path]
                    process.qualityOfService = .utility
                    process.standardOutput = output
                    process.standardError = errors
                    try owner.start(process)
                    let diagnostics = Task.detached(priority: .background) { () -> String in
                        var captured = Data()
                        while let bytes = try? read(errors.fileHandleForReading) {
                            if captured.count < 16384 { captured.append(bytes.prefix(16384 - captured.count)) }
                        }
                        return String(decoding: captured, as: UTF8.self)
                    }
                    var pending = Data()
                    var complete = false
                    var failure: String?
                    while let data = try read(output.fileHandleForReading) {
                        pending.append(data)
                        guard pending.count <= 2 << 20 else { throw WorldError.invalid("The world atlas worker exceeded its message limit") }
                        while let end = pending.firstIndex(of: 10) {
                            let line = Data(pending[..<end])
                            pending.removeSubrange(...end)
                            let prefix = Data("STRUCTURA_ATLAS ".utf8)
                            guard line.starts(with: prefix) else { continue }
                            let event = try JSONDecoder().decode(WorldAtlasEvent.self, from: line.dropFirst(prefix.count))
                            if case .completed(let manifest) = event {
                                try manifest.validate()
                                guard manifest.world.standardizedFileURL.resolvingSymlinksInPath().path == request.world.standardizedFileURL.resolvingSymlinksInPath().path else {
                                    throw WorldError.invalid("The world atlas worker returned another world's coverage")
                                }
                                complete = true
                            }
                            if case .indexed(let index) = event { try index.validate() }
                            if case .footprint(let footprint) = event { try footprint.validate() }
                            if case .overview(let overview) = event { try overview.validate() }
                            if case .tile(let key) = event { _ = try AtlasTileKey(x: key.x, z: key.z, level: key.level, side: key.side) }
                            if case .progress(let value) = event { try value.validate() }
                            if case .statistics(let value) = event { try value.validate() }
                            if case .failed(let reason) = event { failure = reason }
                            continuation.yield(event)
                        }
                    }
                    process.waitUntilExit()
                    let detail = await diagnostics.value
                    if owner.cancelled || process.terminationStatus == 130 { throw CancellationError() }
                    guard process.terminationReason == .exit, process.terminationStatus == 0, complete else {
                        throw WorldError.invalid(failure ?? (detail.isEmpty ? "The world atlas worker stopped before completing its saved overview" : detail))
                    }
                    continuation.finish()
                } catch {
                    owner.cancel()
                    owner.waitForExit()
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private static func read(_ file: FileHandle) throws -> Data? {
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(file.fileDescriptor, $0.baseAddress, $0.count) }
            if count > 0 { return Data(buffer.prefix(count)) }
            if count == 0 { return nil }
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }

    private actor Gate {
        private var current: Control?
        func acquire(_ owner: Control) async {
            guard !owner.cancelled else { return }
            let previous = current
            current = owner
            previous?.cancel()
            await previous?.waitUntilFinished()
        }
        func waitUntilIdle() async { await current?.waitUntilFinished() }
    }

    package final class Control: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false
        private var paused = false
        private var finished = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        var cancelled: Bool { lock.withLock { stopped } }

        package init() {}

        package func setPaused(_ value: Bool) {
            lock.withLock {
                guard !stopped, !finished, paused != value else { return }
                paused = value
                if let process, process.isRunning { kill(process.processIdentifier, value ? SIGSTOP : SIGCONT) }
            }
        }

        func start(_ process: Process) throws {
            try lock.withLock {
                guard !stopped, !finished else { throw CancellationError() }
                self.process = process
                try process.run()
                if paused { kill(process.processIdentifier, SIGSTOP) }
            }
        }
        package func cancel() {
            let state = lock.withLock { () -> (Process?, Bool)? in
                guard !stopped, !finished else { return nil }
                stopped = true
                let wasPaused = paused
                paused = false
                return (self.process, wasPaused)
            }
            guard let state, let process = state.0, process.isRunning else { return }
            if state.1 { kill(process.processIdentifier, SIGCONT) }
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.forceStop()
            }
        }
        func waitForExit() {
            let process = lock.withLock { self.process }
            if let process, process.processIdentifier > 0 { process.waitUntilExit() }
        }
        func waitUntilFinished() async {
            await withCheckedContinuation { continuation in
                let done = lock.withLock {
                    if finished { return true }
                    waiters.append(continuation)
                    return false
                }
                if done { continuation.resume() }
            }
        }
        func finish() {
            let pending = lock.withLock {
                finished = true
                let pending = waiters
                waiters = []
                return pending
            }
            for waiter in pending { waiter.resume() }
        }
        private func forceStop() {
            let process = lock.withLock { self.process }
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
