import Foundation
import WorldModel

extension AnvilReader {
    package func mapCatalog(check: () throws -> Void = {}) throws -> [ColumnAddress: Data] {
        var result: [ColumnAddress: Data] = [:]
        for region in try regionFiles(check: check) {
            guard let header = try region.header(check: check) else { continue }
            let stamp = Data("\(header.size):\(header.modified)".utf8)
            for i in 0..<1024 {
                if i & 255 == 0 { try check() }
                guard header.data[i * 4..<i * 4 + 4].contains(where: { $0 != 0 }) else { continue }
                result[ColumnAddress(x: region.address.x * 32 + i % 32, z: region.address.z * 32 + i / 32)] =
                    stamp + header.data.subdata(in: i * 4..<i * 4 + 4) + header.data.subdata(in: 4096 + i * 4..<4100 + i * 4)
            }
        }
        return result
    }
}
