import Foundation
import Voxel
import WorldModel

extension AnvilReader {
    package func mapCatalog() throws -> [ColumnAddress: Data] {
        let files = try FileManager.default.contentsOfDirectory(at: regions, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        var result: [ColumnAddress: Data] = [:]
        for url in files where url.pathExtension == "mca" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: ".")
            guard parts.count == 3, parts[0] == "r", let rx = Int(parts[1]), let rz = Int(parts[2]),
                (-59_999...59_999).contains(rx), (-59_999...59_999).contains(rz)
            else { continue }
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let stamp = Data("\(attributes.fileSize ?? 0):\(attributes.contentModificationDate?.timeIntervalSince1970 ?? 0)".utf8)
            let file = try FileHandle(forReadingFrom: url)
            let header: Data
            do {
                header = try file.read(upToCount: 8192) ?? Data()
                try file.close()
            } catch {
                try? file.close()
                throw error
            }
            guard header.count == 8192 else { continue }
            for i in 0..<1024 where header[i * 4..<i * 4 + 4].contains(where: { $0 != 0 }) {
                result[ColumnAddress(x: rx * 32 + i % 32, z: rz * 32 + i / 32)] =
                    stamp + header.subdata(in: i * 4..<i * 4 + 4) + header.subdata(in: 4096 + i * 4..<4100 + i * 4)
            }
        }
        return result
    }
}
