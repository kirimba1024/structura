import Foundation

enum AnvilWriter {
    static func patch(_ root: NBT,column: ChunkColumn,patches: [Int: PagePatch]) throws -> NBT {
        guard case .compound(var fields) = root,(2860...3955).contains(column.dataVersion),fields["Level"] == nil else {
            throw WorldError.invalid("World export currently supports Java 1.18–1.21.1 chunks")
        }
        let original = try AnvilReader.column(root,address: column.address,sourceBytes: 0,fingerprint: 0)
        var sections = fields["sections"]?.items ?? [], present = Set<Int>()
        for i in sections.indices {
            guard case .compound(var section) = sections[i],let y = section["Y"]?.integer else { throw WorldError.invalid("Invalid section during export") }
            present.insert(y)
            if let patch = patches[y] { section["block_states"] = blockStates(patch.page) }
            section["SkyLight"] = nil; section["BlockLight"] = nil
            sections[i] = .compound(section)
        }
        for y in patches.keys.sorted() where !present.contains(y) {
            sections.append(.compound(["Y":.byte(Int8(y)),"block_states":blockStates(patches[y]!.page),
                "biomes":.compound(["palette":.list(type: 8,[.string("minecraft:plains")])])]))
        }
        fields["sections"] = .list(type: 10,sections)
        fields["block_entities"] = .list(type: 10,column.blockEntities.map(\.data))
        fields["Heightmaps"] = .compound([:]); fields["isLightOn"] = .byte(0)
        for name in ["block_ticks","fluid_ticks"] {
            guard case .list(let kind,let ticks)? = fields[name] else { continue }
            fields[name] = .list(type: kind,ticks.filter { tick in
                guard let y = tick["y"]?.integer else { return true }
                guard let x = tick["x"]?.integer,let z = tick["z"]?.integer else { return true }
                let sy = floorDiv(y,16)
                guard patches[sy] != nil else { return true }
                let before = original.sections[sy]?.state(x & 15,y & 15,z & 15) ?? BlockFill.air
                let after = column.sections[sy]?.state(x & 15,y & 15,z & 15) ?? BlockFill.air
                return before == after
            })
        }
        return .compound(fields)
    }

    static func blockStates(_ page: SectionPage) -> NBT {
        var fields: [String: NBT] = ["palette":.list(type: 10,page.palette.map(\.nbt))]
        if page.palette.count > 1 {
            let bits = max(4,Int.bitWidth-(page.palette.count-1).leadingZeroBitCount), perWord = 64/bits
            var words = [UInt64](repeating: 0,count: (4096+perWord-1)/perWord)
            for (i,value) in page.indices.enumerated() { words[i/perWord] |= UInt64(value) << (i%perWord*bits) }
            fields["data"] = .longs(words)
        }
        return .compound(fields)
    }

    static func write(_ changes: [ColumnAddress: Data],to regions: URL,removing: Set<ColumnAddress> = []) throws {
        let groups = Dictionary(grouping: Set(changes.keys).union(removing)) { ColumnAddress(x: floorDiv($0.x,32),z: floorDiv($0.z,32)) }
        for (region,addresses) in groups {
            let file = regions.appendingPathComponent("r.\(region.x).\(region.z).mca")
            try FileManager.default.createDirectory(at: regions,withIntermediateDirectories: true)
            var data = try FileManager.default.fileExists(atPath: file.path) ? Data(contentsOf: file) : Data(repeating: 0,count: 8192)
            guard data.count >= 8192,data.count <= 512 << 20 else { throw WorldError.invalid("Invalid region export size") }
            if data.count % 4096 != 0 { data.append(Data(repeating: 0,count: 4096-data.count%4096)) }
            var sectors = try RegionSectors(data)
            func index(_ address: ColumnAddress) -> Int { (address.x-region.x*32)+(address.z-region.z*32)*32 }
            for address in addresses { sectors.release(index(address)) }
            for address in addresses.sorted() {
                if removing.contains(address) {
                    let index = index(address)
                    data.replaceSubrange(index*4..<(index*4+4),with: [UInt8](repeating: 0,count: 4))
                    data.replaceSubrange(4096+index*4..<(4100+index*4),with: [UInt8](repeating: 0,count: 4))
                    continue
                }
                let compressed = try Deflater.encode(changes[address]!),external = compressed.count+5 > 255*4096
                let payload = external ? Data() : compressed,count = external ? 1 : (compressed.count+5+4095)/4096
                let sector = sectors.allocate(count,for: index(address))
                guard sector <= 0xffffff,sector+count <= (512 << 20)/4096 else { throw WorldError.invalid("The edited region exceeds its sector limit") }
                if external { try DurableFile.write(compressed,to: regions.appendingPathComponent("c.\(address.x).\(address.z).mcc")) }
                var record = Data()
                var length = UInt32(payload.count+1).bigEndian
                withUnsafeBytes(of: &length) { record.append(contentsOf: $0) }
                record.append(external ? 0x82 : 2); record.append(payload)
                record.append(Data(repeating: 0,count: count*4096-record.count))
                if (sector+count)*4096 > data.count { data.append(Data(repeating: 0,count: (sector+count)*4096-data.count)) }
                data.replaceSubrange(sector*4096..<(sector+count)*4096,with: record)
                let index = index(address)
                var location = UInt32(sector<<8|count).bigEndian
                withUnsafeBytes(of: &location) { data.replaceSubrange(index*4..<(index*4+4),with: $0) }
                var timestamp = UInt32(Date().timeIntervalSince1970).bigEndian
                withUnsafeBytes(of: &timestamp) { data.replaceSubrange(4096+index*4..<(4100+index*4),with: $0) }
            }
            data.count = sectors.byteCount
            try data.write(to: file,options: .atomic)
        }
    }
}

extension BlockState {
    var nbt: NBT {
        var fields: [String: NBT] = ["Name":.string(name)]
        if !properties.isEmpty { fields["Properties"] = .compound(properties.mapValues(NBT.string)) }
        return .compound(fields)
    }
}
