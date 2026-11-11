import AtlasCore
import Darwin
import Foundation
import Synchronization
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
        let reader = EventReader(request: request, executable: executable, control: control)
        return AsyncThrowingStream(unfolding: { try await reader.next() })
    }

    private static let io = DispatchQueue(label: "Structura atlas process I/O", qos: .utility)

    private final class EventReader: @unchecked Sendable {
        private let request: WorldAtlasRequest
        private let executable: URL
        private let control: Control
        private let admission: Task<Void, Never>
        private var folder: URL?
        private var process: Process?
        private var output: Pipe?
        private var errors: Pipe?
        private var diagnostics: Diagnostics?
        private var pending = Data()
        private var complete = false
        private var failure: String?
        private var closed = false

        init(request: WorldAtlasRequest, executable: URL, control: Control) {
            self.request = request
            self.executable = executable
            self.control = control
            admission = Task { await WorldAtlasProcess.gate.acquire(control) }
            control.whenCancelled { [weak self] in self?.retire() }
        }

        deinit {
            if !closed {
                control.cancel()
                let control = control
                let admission = admission
                let output = output
                let errors = errors
                let diagnostics = diagnostics
                let folder = folder
                Task {
                    await admission.value
                    WorldAtlasProcess.io.async { _ = Self.cleanup(control: control, output: output, errors: errors, diagnostics: diagnostics, folder: folder) }
                }
            }
        }

        private func retire() {
            Task { [self] in
                await admission.value
                WorldAtlasProcess.io.async { _ = self.close() }
            }
        }

        func next() async throws -> WorldAtlasEvent? {
            try await withTaskCancellationHandler {
                await admission.value
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    WorldAtlasProcess.io.async {
                        do { continuation.resume(returning: try self.readNext()) } catch {
                            self.control.cancel()
                            _ = self.close()
                            continuation.resume(throwing: error)
                        }
                    }
                }
            } onCancel: {
                control.cancel()
            }
        }

        private func start() throws {
            try request.validate()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("structura-atlas-" + request.token.uuidString, isDirectory: true)
            self.folder = folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("request.json")
            let encoded = try JSONEncoder().encode(request)
            guard encoded.count <= 65_536 else { throw WorldError.invalid("The world atlas request exceeds its limit") }
            try encoded.write(to: file, options: .atomic)
            let process = Process()
            let output = Pipe()
            let errors = Pipe()
            let input = Pipe()
            self.process = process
            self.output = output
            self.errors = errors
            diagnostics = Diagnostics(file: errors.fileHandleForReading)
            process.executableURL = executable
            process.arguments = ["--atlas-worker", file.path]
            process.qualityOfService = .utility
            process.standardOutput = output
            process.standardError = errors
            process.standardInput = input
            control.connect(input.fileHandleForWriting)
            try control.start(process)
            try? input.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
        }

        private func readNext() throws -> WorldAtlasEvent? {
            guard !control.cancelled else { throw CancellationError() }
            guard !closed else { return nil }
            if process == nil { try start() }
            guard let process, let output else { return nil }
            while true {
                guard !control.cancelled else { throw CancellationError() }
                if let end = pending.firstIndex(of: 10) {
                    let line = Data(pending[..<end])
                    pending.removeSubrange(...end)
                    let prefix = Data("STRUCTURA_ATLAS ".utf8)
                    guard line.starts(with: prefix) else { continue }
                    let event = try JSONDecoder().decode(WorldAtlasEvent.self, from: line.dropFirst(prefix.count))
                    switch event {
                    case .completed(let manifest):
                        try manifest.validate()
                        guard
                            manifest.world.standardizedFileURL.resolvingSymlinksInPath().path
                                == request.world.standardizedFileURL.resolvingSymlinksInPath().path
                        else {
                            throw WorldError.invalid("The world atlas worker returned another world's coverage")
                        }
                        complete = true
                    case .indexed(let index): try index.validate()
                    case .footprint(let footprint): try footprint.validate()
                    case .overview(let overview): try overview.validate()
                    case .tile(let key): _ = try AtlasTileKey(x: key.x, z: key.z, level: key.level, side: key.side)
                    case .progress(let value): try value.validate()
                    case .statistics(let value): try value.validate()
                    case .failed(let reason): failure = reason
                    case .cache: break
                    case .issue: break
                    case .removed(let keys):
                        guard keys.count <= 64 else { throw WorldError.invalid("Too many evicted atlas tiles") }
                        for key in keys { _ = try AtlasTileKey(x: key.x, z: key.z, level: key.level, side: key.side) }
                    }
                    return event
                }
                if let data = try WorldAtlasProcess.read(output.fileHandleForReading) {
                    pending.append(data)
                    guard pending.count <= 2 << 20 else { throw WorldError.invalid("The world atlas worker exceeded its message limit") }
                } else {
                    let detail = close()
                    if control.cancelled || process.terminationStatus == 130 { throw CancellationError() }
                    guard process.terminationReason == .exit, process.terminationStatus == 0, complete else {
                        throw WorldError.invalid(failure ?? (detail.isEmpty ? "The world atlas worker stopped before completing its saved overview" : detail))
                    }
                    return nil
                }
            }
        }

        private func close() -> String {
            guard !closed else { return "" }
            closed = true
            return Self.cleanup(control: control, output: output, errors: errors, diagnostics: diagnostics, folder: folder)
        }

        private static func cleanup(control: Control, output: Pipe?, errors: Pipe?, diagnostics: Diagnostics?, folder: URL?) -> String {
            try? output?.fileHandleForWriting.close()
            try? errors?.fileHandleForWriting.close()
            control.waitForExit()
            let detail = diagnostics?.result() ?? ""
            try? output?.fileHandleForReading.close()
            try? errors?.fileHandleForReading.close()
            if let folder { try? FileManager.default.removeItem(at: folder) }
            control.finish()
            return detail
        }
    }

    private final class Diagnostics: Sendable {
        private struct State {
            var data = Data()
            var stopped = false
        }
        private let state = Mutex(State())
        private let done = DispatchGroup()
        private let file: FileHandle

        init(file: FileHandle) {
            self.file = file
            done.enter()
            file.readabilityHandler = { [self] file in
                do {
                    if let bytes = try WorldAtlasProcess.read(file) {
                        state.withLock { value in
                            if !value.stopped, value.data.count < 16_384 { value.data.append(bytes.prefix(16_384 - value.data.count)) }
                        }
                    } else {
                        finish()
                    }
                } catch { finish() }
            }
        }

        private func finish() {
            let finished = state.withLock {
                guard !$0.stopped else { return false }
                $0.stopped = true
                return true
            }
            if finished {
                file.readabilityHandler = nil
                done.leave()
            }
        }

        func result() -> String {
            done.wait()
            return state.withLock { String(decoding: $0.data, as: UTF8.self) }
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
        private let termination = DispatchGroup()
        private var cancellation: (@Sendable () -> Void)?
        private var process: Process?
        private var stopped = false
        private var paused = false
        private var finished = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var input: FileHandle?
        private var demand: Data?
        private var retryScheduled = false
        var cancelled: Bool { lock.withLock { stopped } }

        package init() {}

        package func update(_ value: WorldAtlasDemand) {
            guard let data = try? JSONEncoder().encode(value), data.count < 512 else { return }
            lock.withLock { demand = data + Data([10]) }
            flush()
        }

        func connect(_ file: FileHandle) {
            _ = fcntl(file.fileDescriptor, F_SETFL, fcntl(file.fileDescriptor, F_GETFL) | O_NONBLOCK)
            _ = fcntl(file.fileDescriptor, F_SETNOSIGPIPE, 1)
            lock.withLock { input = file }
            flush()
        }

        private func flush() {
            let retry = lock.withLock {
                guard !stopped, !finished, !paused, let input, let demand else { return false }
                let written = demand.withUnsafeBytes { Darwin.write(input.fileDescriptor, $0.baseAddress, $0.count) }
                if written == demand.count { self.demand = nil }
                guard written < 0, errno == EAGAIN || errno == EINTR, !retryScheduled else { return false }
                retryScheduled = true
                return true
            }
            if retry {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self else { return }
                    lock.withLock { retryScheduled = false }
                    flush()
                }
            }
        }

        package func setPaused(_ value: Bool) {
            lock.withLock {
                guard !stopped, !finished, paused != value else { return }
                paused = value
                if let process, process.isRunning { kill(process.processIdentifier, value ? SIGSTOP : SIGCONT) }
            }
            if !value { flush() }
        }

        func start(_ process: Process) throws {
            try lock.withLock {
                guard !stopped, !finished else { throw CancellationError() }
                self.process = process
                let termination = termination
                termination.enter()
                process.terminationHandler = { _ in termination.leave() }
                do {
                    try process.run()
                    if paused { kill(process.processIdentifier, SIGSTOP) }
                } catch {
                    process.terminationHandler = nil
                    termination.leave()
                    throw error
                }
            }
        }
        func whenCancelled(_ action: @escaping @Sendable () -> Void) {
            let cancelled = lock.withLock {
                guard !finished else { return false }
                guard !stopped else { return true }
                cancellation = action
                return false
            }
            if cancelled { action() }
        }

        package func cancel() {
            let state = lock.withLock { () -> (Process?, Bool, (@Sendable () -> Void)?)? in
                guard !stopped, !finished else { return nil }
                stopped = true
                let wasPaused = paused
                paused = false
                let action = cancellation
                cancellation = nil
                return (self.process, wasPaused, action)
            }
            guard let state else { return }
            if let process = state.0, process.isRunning {
                if state.1 { kill(process.processIdentifier, SIGCONT) }
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.forceStop()
                }
            }
            state.2?()
        }
        func waitForExit() {
            termination.wait()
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
                try? input?.close()
                input = nil
                cancellation = nil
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
