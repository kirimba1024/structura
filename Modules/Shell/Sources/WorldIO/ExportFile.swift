import WorldModel
import Foundation

struct ExportTooLarge: LocalizedError {
    let format: String
    let limit: Int
    var errorDescription: String? { "\(format) would exceed \(limit >> 20) MiB" }
}

final class ExportFile {
    private let handle: FileHandle
    private var closed = false
    private var buffer = Data()
    private(set) var written = 0

    init(_ url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path,contents: nil) else { throw WorldError.invalid("Unable to create \(url.lastPathComponent)") }
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1 << 20)
    }

    func write(_ text: String) throws { try write(Data(text.utf8)) }

    func write(_ data: Data) throws {
        guard !closed else { throw WorldError.invalid("The export file is closed") }
        buffer.append(data); written += data.count
        if buffer.count >= 1 << 20 { try flush() }
    }

    func close() throws {
        guard !closed else { return }
        try flush()
        try handle.synchronize()
        try handle.close()
        closed = true
    }

    deinit { if !closed { try? handle.close() } }

    private func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}

extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
