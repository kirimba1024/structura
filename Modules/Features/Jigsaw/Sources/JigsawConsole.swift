import Darwin
import FileIO
import Foundation
import JigsawCore
import WorldModel

final class JigsawConsole {
    let process = Process()
    let log: URL
    private let input = Pipe()
    private let output: FileHandle
    private let reader: FileHandle
    private let deadline: Double
    private let check: @Sendable () throws -> Void
    private let progress: @Sendable (String) -> Void
    private var lastProgress = 0.0
    private var readBytes = 0
    private(set) var transcript = ""
    private(set) var commands: [String] = []

    init(
        java: URL, jar: URL, directory: URL, heap: Int, timeout: Double, check: @escaping @Sendable () throws -> Void,
        progress: @escaping @Sendable (String) -> Void
    ) throws {
        log = directory.appendingPathComponent("server.log")
        try DurableFile.write(Data(), to: log)
        output = try FileHandle(forWritingTo: log)
        reader = try FileHandle(forReadingFrom: log)
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        self.check = check
        self.progress = progress
        process.executableURL = java
        process.arguments = [
            "-Xms256M", "-Xmx\(heap)M", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-Duser.language=en", "-Duser.country=US", "-jar", jar.path,
            "nogui",
        ]
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        process.qualityOfService = .utility
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw WorldError.invalid("Cannot prepare the server console") }
        let descriptor = input.fileHandleForWriting.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags != -1, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) != -1 else {
            throw WorldError.invalid("Cannot prepare a cancellable server console")
        }
    }

    func start() throws {
        try check()
        try process.run()
        _ = setpriority(PRIO_PROCESS, UInt32(process.processIdentifier), 10)
        try record(status: "running")
        try wait("Starting Minecraft") { $0.contains("Done (") }
        guard transcript.contains("Starting minecraft server version " + JigsawProfile.minecraft) else {
            throw WorldError.invalid("The running server is not Minecraft 1.21.1")
        }
    }

    func send(_ value: String) throws {
        try check()
        guard process.isRunning, commands.count < 8192, !value.contains("\n"), value.utf8.count <= 8192 else {
            throw WorldError.invalid("The test server console is closed or exceeded its command budget")
        }
        try write(Data((value + "\n").utf8), until: min(deadline, ProcessInfo.processInfo.systemUptime + 5))
        commands.append(value)
    }

    private func write(_ data: Data, until limit: Double, cancellable: Bool = true) throws {
        let descriptor = input.fileHandleForWriting.fileDescriptor
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                if cancellable { try check() }
                guard process.isRunning else { throw WorldError.invalid("The Minecraft console is closed") }
                guard ProcessInfo.processInfo.systemUptime < limit else { throw WorldError.invalid("Minecraft timed out while accepting a console command") }
                let written = Darwin.write(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                let cause = errno
                if written < 0, cause == EINTR { continue }
                guard written < 0, cause == EAGAIN || cause == EWOULDBLOCK else {
                    throw POSIXError(POSIXErrorCode(rawValue: cause) ?? .EIO)
                }
                var pending = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                let result = Darwin.poll(&pending, 1, 50)
                if result < 0, errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        }
    }

    func wait(_ phase: String, until ready: (String) -> Bool) throws {
        while true {
            try check()
            try poll()
            if ready(transcript) { return }
            guard process.isRunning else { throw WorldError.invalid("Minecraft exited during " + phase + ". See " + log.path) }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("Minecraft timed out during " + phase) }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastProgress >= 1 {
                progress(phase)
                lastProgress = now
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    func load(center: BlockPosition, radius: Int) throws -> [ColumnAddress] {
        let cx = Int(floor(Double(center.x) / 16))
        let cz = Int(floor(Double(center.z) / 16))
        let columns = (-radius...radius).flatMap { dz in (-radius...radius).map { dx in ColumnAddress(x: cx + dx, z: cz + dz) } }
        guard columns.count <= 512 else { throw WorldError.invalid("The runtime area exceeds 512 chunks") }
        for dz in -radius...radius { try send("forceload add \((cx-radius)*16) \((cz+dz)*16) \((cx+radius)*16) \((cz+dz)*16)") }
        let prefix = "STRUCTURA_LOADED_" + UUID().uuidString.replacingOccurrences(of: "-", with: "") + "_"
        var pending = Set(columns.indices)
        while !pending.isEmpty {
            for index in pending.sorted() {
                let column = columns[index]
                try send("execute if loaded \(column.x*16) 0 \(column.z*16) run say " + prefix + String(index) + "_OK")
            }
            let barrier = "STRUCTURA_BARRIER_" + UUID().uuidString
            try send("say " + barrier)
            try wait("Loading the test chunks") { $0.contains(barrier) }
            pending = pending.filter { !transcript.contains(prefix + String($0) + "_OK") }
            if !pending.isEmpty { try pause(0.25) }
        }
        try record(status: "chunks_ready")
        return columns
    }

    func pause(_ seconds: Double) throws {
        let finish = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < finish {
            try check()
            try poll()
            guard process.isRunning, ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("Minecraft stopped or timed out") }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    func finish() throws {
        let marker = "STRUCTURA_SAVED_" + UUID().uuidString
        try send("save-all flush")
        try send("say " + marker)
        try wait("Saving the test world") { $0.contains(marker) }
        try send("stop")
        try wait("Stopping Minecraft") { _ in !self.process.isRunning }
        process.waitUntilExit()
        try poll()
        guard process.terminationStatus == 0 else { throw WorldError.invalid("Minecraft exited with code \(process.terminationStatus)") }
        let errors = transcript.split(separator: "\n").filter { $0.contains("/ERROR]") || $0.contains("/FATAL]") }
        guard errors.isEmpty else { throw WorldError.invalid("Minecraft reported errors:\n" + errors.prefix(8).joined(separator: "\n")) }
        try record(status: "stopped")
    }

    func stop() {
        if process.isRunning {
            let end = ProcessInfo.processInfo.systemUptime + 5
            let sent: Bool
            do {
                try write(Data("stop\n".utf8), until: min(end, ProcessInfo.processInfo.systemUptime + 0.1), cancellable: false)
                sent = true
            } catch { sent = false }
            while sent && process.isRunning && ProcessInfo.processInfo.systemUptime < end { Thread.sleep(forTimeInterval: 0.05) }
            if process.isRunning {
                process.terminate()
                let end = ProcessInfo.processInfo.systemUptime + 2
                while process.isRunning && ProcessInfo.processInfo.systemUptime < end { Thread.sleep(forTimeInterval: 0.05) }
            }
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
        try? poll()
        try? input.fileHandleForWriting.close()
        try? output.close()
        try? reader.close()
    }

    func record(status: String) throws {
        let value: [String: Any] = [
            "pid": process.processIdentifier, "executable": process.executableURL?.path ?? "", "arguments": process.arguments ?? [],
            "directory": process.currentDirectoryURL?.path ?? "", "commands": commands, "status": status,
        ]
        try DurableFile.write(
            JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]),
            to: log.deletingLastPathComponent().appendingPathComponent("process.json"))
    }

    private func poll() throws {
        let bytes = try reader.read(upToCount: (1 << 20)) ?? Data()
        readBytes += bytes.count
        guard readBytes <= 16 << 20 else { throw WorldError.invalid("Minecraft exceeded its 16 MiB console log budget") }
        transcript += String(decoding: bytes, as: UTF8.self)
        let size = try output.seekToEnd()
        guard size <= 16 << 20 else { throw WorldError.invalid("Minecraft exceeded its 16 MiB console log budget") }
    }

    deinit { stop() }
}
