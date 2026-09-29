import Foundation

enum USDZArchive {
    static let limit = 512 << 20

    static func write(_ files: [(String,Data)],to destination: URL) throws {
        guard !files.isEmpty,files.count < 65535,["usd","usda","usdc"].contains(URL(fileURLWithPath: files[0].0).pathExtension),Set(files.map(\.0)).count == files.count else { throw WorldError.invalid("Invalid USDZ package entries") }
        var archive = Data(),central = Data()
        for (name,bytes) in files {
            let filename = Data(name.utf8)
            guard !name.contains("/"),!name.contains("\\"),filename.count < 65535 else { throw WorldError.invalid("Invalid USDZ package entry name") }
            guard bytes.count < limit,archive.count+bytes.count < limit else { throw ExportTooLarge(format: "USDZ",limit: limit) }
            let offset = UInt32(archive.count),checksum = Inflater.checksum(bytes)
            var padding = (64-(archive.count+30+filename.count)%64)%64
            if padding > 0 && padding < 4 { padding += 64 }
            NativeExport.append(UInt32(0x04034b50),to: &archive)
            for n: UInt16 in [20,0x800,0,0,0] { NativeExport.append(n,to: &archive) }
            for n in [checksum,UInt32(bytes.count),UInt32(bytes.count)] { NativeExport.append(n,to: &archive) }
            NativeExport.append(UInt16(filename.count),to: &archive); NativeExport.append(UInt16(padding),to: &archive)
            archive.append(filename)
            if padding > 0 {
                NativeExport.append(UInt16(0x1986),to: &archive); NativeExport.append(UInt16(padding-4),to: &archive)
                archive.append(Data(repeating: 0,count: padding-4))
            }
            archive.append(bytes)
            NativeExport.append(UInt32(0x02014b50),to: &central)
            for n: UInt16 in [20,20,0x800,0,0,0] { NativeExport.append(n,to: &central) }
            for n in [checksum,UInt32(bytes.count),UInt32(bytes.count)] { NativeExport.append(n,to: &central) }
            for n: UInt16 in [UInt16(filename.count),0,0,0,0] { NativeExport.append(n,to: &central) }
            NativeExport.append(UInt32(0),to: &central); NativeExport.append(offset,to: &central); central.append(filename)
        }
        let offset = UInt32(archive.count)
        archive.append(central); NativeExport.append(UInt32(0x06054b50),to: &archive)
        for n: UInt16 in [0,0,UInt16(files.count),UInt16(files.count)] { NativeExport.append(n,to: &archive) }
        NativeExport.append(UInt32(central.count),to: &archive); NativeExport.append(offset,to: &archive); NativeExport.append(UInt16(0),to: &archive)
        try DurableFile.write(archive,to: destination)
    }
}
