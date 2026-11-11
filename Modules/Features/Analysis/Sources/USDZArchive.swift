import FileIO
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package enum USDZArchive {
    package static let limit = 512 << 20

    package static func write(_ files: [(String, Data)], to destination: URL) throws {
        guard !files.isEmpty, files.count < 65535, ["usd", "usda", "usdc"].contains(URL(fileURLWithPath: files[0].0).pathExtension),
            Set(files.map(\.0)).count == files.count
        else { throw WorldError.invalid("Invalid USDZ package entries") }
        var archive = Data()
        var central = Data()
        for (name, bytes) in files {
            let filename = Data(name.utf8)
            guard !name.contains("/"), !name.contains("\\"), filename.count < 65535 else { throw WorldError.invalid("Invalid USDZ package entry name") }
            guard bytes.count < limit, archive.count + bytes.count < limit else { throw ExportTooLarge(format: "USDZ", limit: limit) }
            let offset = UInt32(archive.count)
            let checksum = Inflater.checksum(bytes)
            var padding = (64 - (archive.count + 30 + filename.count) % 64) % 64
            if padding > 0 && padding < 4 { padding += 64 }
            archive.appendLittleEndian(UInt32(0x0403_4b50))
            for n: UInt16 in [20, 0x800, 0, 0, 0] { archive.appendLittleEndian(n) }
            for n in [checksum, UInt32(bytes.count), UInt32(bytes.count)] { archive.appendLittleEndian(n) }
            archive.appendLittleEndian(UInt16(filename.count))
            archive.appendLittleEndian(UInt16(padding))
            archive.append(filename)
            if padding > 0 {
                archive.appendLittleEndian(UInt16(0x1986))
                archive.appendLittleEndian(UInt16(padding - 4))
                archive.append(Data(repeating: 0, count: padding - 4))
            }
            archive.append(bytes)
            central.appendLittleEndian(UInt32(0x0201_4b50))
            for n: UInt16 in [20, 20, 0x800, 0, 0, 0] { central.appendLittleEndian(n) }
            for n in [checksum, UInt32(bytes.count), UInt32(bytes.count)] { central.appendLittleEndian(n) }
            for n: UInt16 in [UInt16(filename.count), 0, 0, 0, 0] { central.appendLittleEndian(n) }
            central.appendLittleEndian(UInt32(0))
            central.appendLittleEndian(offset)
            central.append(filename)
        }
        let offset = UInt32(archive.count)
        archive.append(central)
        archive.appendLittleEndian(UInt32(0x0605_4b50))
        for n: UInt16 in [0, 0, UInt16(files.count), UInt16(files.count)] { archive.appendLittleEndian(n) }
        archive.appendLittleEndian(UInt32(central.count))
        archive.appendLittleEndian(offset)
        archive.appendLittleEndian(UInt16(0))
        try DurableFile.write(archive, to: destination)
    }
}
