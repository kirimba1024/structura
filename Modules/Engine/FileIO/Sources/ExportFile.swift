import Foundation
import WorldModel

package struct ExportTooLarge: LocalizedError {
    package let format: String
    package let limit: Int
    package var errorDescription: String? { "\(format) would exceed \(limit >> 20) MiB" }
    package init(format: String, limit: Int) {
        self.format = format
        self.limit = limit
    }
}

package final class ExportFile {
    private let handle: FileHandle
    private let limit: Int
    private let format: String
    private var closed = false
    private var buffer = Data()
    package private(set) var written = 0

    package init(_ url: URL, limit: Int = .max, format: String = "Export") throws {
        guard limit >= 0 else { throw WorldError.invalid("Invalid export size limit") }
        self.limit = limit
        self.format = format
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw WorldError.invalid("Unable to create \(url.lastPathComponent)") }
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(min(limit, 1 << 20))
    }

    package func write(_ text: String) throws { try write(Data(text.utf8)) }

    package func write(_ data: Data) throws {
        guard !closed else { throw WorldError.invalid("The export file is closed") }
        guard data.count <= limit - written else { throw ExportTooLarge(format: format, limit: limit) }
        buffer.append(data)
        written += data.count
        if buffer.count >= 1 << 20 { try flush() }
    }

    package func close() throws {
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
    package mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
