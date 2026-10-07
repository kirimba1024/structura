import XCTest
@testable import Structura

final class ObjectIconResourceTests: XCTestCase {
    private let prefix = "assets/journeymap/icon/entity/"

    func testOutlinedPNGAndNamespacesReplaceModelIcons() throws {
        let plain = try png([200,60,20,255]),outline = try png([20,60,200,255])
        let icons = try ObjectIcons.load(archive([
            (prefix+"minecraft/donkey.png",plain),(prefix+"minecraft/donkey_outline.png",outline),
            (prefix+"example/animals/test.png",plain)]))
        XCTAssertEqual(icons.count,2)
        XCTAssertEqual(icons["minecraft:donkey"]?.pixels,[20,60,200,255])
        XCTAssertEqual(icons["minecraft:donkey"]?.outlined,true)
        var models = try XCTUnwrap(MaterialLibrary.load(from: LaunchOptions([]).assetURL()).objects)
        models.icons = icons
        for id in ["minecraft:donkey","example:animals/test"] {
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(["id":.string(id),"Pos":.list(type: 6,[.double(0),.double(0),.double(0)])])])).first)
            XCTAssertEqual(EntityIcons.key(entity,models: models),"icon|"+id)
            let icon = try XCTUnwrap(EntityIcons.icon(entity,models: models))
            XCTAssertLessThanOrEqual(max(icon.width,icon.height),26)
            XCTAssertTrue(stride(from: 3,to: icon.pixels.count,by: 4).contains { icon.pixels[$0] == 255 })
        }
    }

    func testUnrelatedFilesAndInvalidPathsAreIgnored() throws {
        let data = Data("unrelated content".utf8)
        let icons = try ObjectIcons.load(archive([
            ("setup.command",data),(prefix+"minecraft/../donkey.png",data),
            (prefix+"minecraft//donkey.png",data),(prefix+"minecraft/donkey.png.exe",data),
            (prefix+"minecraft/DONKEY.png",data),(prefix+"minecraft/_outline.png",data)]))
        XCTAssertTrue(icons.isEmpty)
    }

    func testInvalidPNGDimensionsAndEmptyIconsAreRejected() throws {
        for data in [Data([1,2,3]),try png([0,0,0,0]),try png([200,100,50,255],width: 129)] {
            XCTAssertThrowsError(try ObjectIcons.load(archive([(prefix+"minecraft/donkey.png",data)])))
        }
    }

    func testArchiveByteCountAndDecodedMemoryAreBounded() throws {
        let path = prefix+"minecraft/donkey.png",png = try png([200,100,50,255])
        let valid = try archive([(path,png)])
        XCTAssertEqual(try valid.read(path,limit: png.count),png)
        XCTAssertThrowsError(try valid.read(path,limit: png.count-1))
        XCTAssertThrowsError(try ObjectIcons.load(archive([(prefix+"minecraft/donkey.png",Data(repeating: 0,count: (256 << 10)+1))])))
        let tooMany = (0..<513).map { (prefix+"example/mob_\($0).png",Data()) }
        XCTAssertThrowsError(try ObjectIcons.load(archive(tooMany)))
        let large = try self.png([200,100,50,255],width: 128,height: 128)
        XCTAssertThrowsError(try ObjectIcons.load(archive((0..<129).map { (prefix+"example/mob_\($0).png",large) })))
    }

    func testPackPriorityUpdatesIconsAndResourceFingerprint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jar = try LaunchOptions([]).assetURL(),path = prefix+"minecraft/donkey.png"
        let first = directory.appendingPathComponent("first.zip"),second = directory.appendingPathComponent("second.zip")
        try archive([(path,try png([200,60,20,255]))]).data.write(to: first)
        try archive([(path,try png([20,60,200,255]))]).data.write(to: second)
        let a = try ObjectModels.load(ZipArchive(url: jar,packs: [first]))
        let b = try ObjectModels.load(ZipArchive(url: jar,packs: [first,second]))
        XCTAssertEqual(a.icons["minecraft:donkey"]?.pixels,[200,60,20,255])
        XCTAssertEqual(b.icons["minecraft:donkey"]?.pixels,[20,60,200,255])
        XCTAssertNotEqual(a.fingerprint,b.fingerprint)
    }

    private func png(_ pixel: [UInt8],width: Int = 1,height: Int = 1) throws -> Data {
        try ExportImages.png(Array(repeating: pixel,count: width*height).flatMap { $0 },width: width,height: height)
    }

    private func archive(_ files: [(String,Data)]) throws -> ZipArchive {
        var data = Data(),directory = Data()
        for (name,bytes) in files {
            let filename = Data(name.utf8),offset = UInt32(data.count),crc = Inflater.checksum(bytes)
            data.appendLittleEndian(UInt32(0x04034b50))
            for value: UInt16 in [20,0,0,0,0] { data.appendLittleEndian(value) }
            for value in [crc,UInt32(bytes.count),UInt32(bytes.count)] { data.appendLittleEndian(value) }
            data.appendLittleEndian(UInt16(filename.count)); data.appendLittleEndian(UInt16(0))
            data.append(filename); data.append(bytes)
            directory.appendLittleEndian(UInt32(0x02014b50))
            for value: UInt16 in [20,20,0,0,0,0] { directory.appendLittleEndian(value) }
            for value in [crc,UInt32(bytes.count),UInt32(bytes.count)] { directory.appendLittleEndian(value) }
            for value: UInt16 in [UInt16(filename.count),0,0,0,0] { directory.appendLittleEndian(value) }
            directory.appendLittleEndian(UInt32(0)); directory.appendLittleEndian(offset); directory.append(filename)
        }
        let offset = UInt32(data.count)
        data.append(directory); data.appendLittleEndian(UInt32(0x06054b50))
        for value: UInt16 in [0,0,UInt16(files.count),UInt16(files.count)] { data.appendLittleEndian(value) }
        data.appendLittleEndian(UInt32(directory.count)); data.appendLittleEndian(offset); data.appendLittleEndian(UInt16(0))
        return try ZipArchive(data: data)
    }
}
