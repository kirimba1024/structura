import FileIO
import Foundation
import WorldModel

package struct AnvilRegion: Sendable {
    package let file: URL
    package let address: ColumnAddress

    package func columns(check: () throws -> Void = {}) throws -> [ColumnAddress] {
        guard let header = try header(check: check)?.data else { return [] }
        var result: [ColumnAddress] = []
        for index in 0..<1024 {
            if index & 255 == 0 { try check() }
            if header[index * 4..<index * 4 + 4].contains(where: { $0 != 0 }) {
                result.append(ColumnAddress(x: address.x * 32 + index % 32, z: address.z * 32 + index / 32))
            }
        }
        return result
    }

    func header(check: () throws -> Void) throws -> (data: Data, size: Int64, modified: TimeInterval)? {
        try check()
        let (handle, size, modified) = try FileInput.open(file)
        defer { try? handle.close() }
        if size == 0 { return nil }
        guard size >= 8192 else { throw WorldError.invalid("Truncated region header: \(file.lastPathComponent)") }
        try check()
        let data = try handle.read(upToCount: 8192) ?? Data()
        guard data.count == 8192 else { throw WorldError.invalid("Truncated region header: \(file.lastPathComponent)") }
        return (data, size, modified)
    }
}

extension AnvilReader {
    package func regionFiles(check: () throws -> Void = {}) throws -> [AnvilRegion] {
        try check()
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: regions, includingPropertiesForKeys: nil) } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        var result: [AnvilRegion] = []
        for file in files where file.pathExtension == "mca" {
            try check()
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: ".")
            guard parts.count == 3, parts[0] == "r", let x = Int(parts[1]), let z = Int(parts[2]),
                (-59_999...59_999).contains(x), (-59_999...59_999).contains(z)
            else { continue }
            result.append(AnvilRegion(file: file, address: ColumnAddress(x: x, z: z)))
        }
        return result.sorted { $0.address < $1.address }
    }
}
