import XCTest
@testable import Structura

final class ObjectIconResourceTests: XCTestCase {
    private let prefix = "assets/journeymap/icon/entity/"

    func testOutlinedPNGAndNamespacesReplaceModelIcons() throws {
        let plain = try png([200,60,20,255]),outline = try png([20,60,200,255])
        let icons = try ObjectIcons.load(TestResources.archive([
            (prefix+"minecraft/donkey.png",plain),(prefix+"minecraft/donkey_outline.png",outline),
            (prefix+"example/animals/test.png",plain)]))
        XCTAssertEqual(icons.count,2)
        XCTAssertEqual(icons["minecraft:donkey"]?.pixels,[20,60,200,255])
        XCTAssertEqual(icons["minecraft:donkey"]?.outlined,true)
        var models = try XCTUnwrap(TestResources.materials().objects)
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
        let icons = try ObjectIcons.load(TestResources.archive([
            ("setup.command",data),(prefix+"minecraft/../donkey.png",data),
            (prefix+"minecraft//donkey.png",data),(prefix+"minecraft/donkey.png.exe",data),
            (prefix+"minecraft/DONKEY.png",data),(prefix+"minecraft/_outline.png",data)]))
        XCTAssertTrue(icons.isEmpty)
    }

    func testInvalidPNGDimensionsAndEmptyIconsAreRejected() throws {
        for data in [Data([1,2,3]),try png([0,0,0,0]),try png([200,100,50,255],width: 129)] {
            XCTAssertThrowsError(try ObjectIcons.load(TestResources.archive([(prefix+"minecraft/donkey.png",data)])))
        }
    }

    func testArchiveByteCountAndDecodedMemoryAreBounded() throws {
        let path = prefix+"minecraft/donkey.png",png = try png([200,100,50,255])
        let valid = try TestResources.archive([(path,png)])
        XCTAssertEqual(try valid.read(path,limit: png.count),png)
        XCTAssertThrowsError(try valid.read(path,limit: png.count-1))
        XCTAssertThrowsError(try ObjectIcons.load(TestResources.archive([(prefix+"minecraft/donkey.png",Data(repeating: 0,count: (256 << 10)+1))])))
        let tooMany = (0..<513).map { (prefix+"example/mob_\($0).png",Data()) }
        XCTAssertThrowsError(try ObjectIcons.load(TestResources.archive(tooMany)))
        let large = try self.png([200,100,50,255],width: 128,height: 128)
        XCTAssertThrowsError(try ObjectIcons.load(TestResources.archive((0..<129).map { (prefix+"example/mob_\($0).png",large) })))
    }

    func testPackPriorityUpdatesIconsAndResourceFingerprint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jar = try LaunchOptions([]).assetURL(),path = prefix+"minecraft/donkey.png"
        let first = directory.appendingPathComponent("first.zip"),second = directory.appendingPathComponent("second.zip")
        try TestResources.archive([(path,try png([200,60,20,255]))]).data.write(to: first)
        try TestResources.archive([(path,try png([20,60,200,255]))]).data.write(to: second)
        let a = try ObjectModels.load(ZipArchive(url: jar,packs: [first]))
        let b = try ObjectModels.load(ZipArchive(url: jar,packs: [first,second]))
        XCTAssertEqual(a.icons["minecraft:donkey"]?.pixels,[200,60,20,255])
        XCTAssertEqual(b.icons["minecraft:donkey"]?.pixels,[20,60,200,255])
        XCTAssertNotEqual(a.fingerprint,b.fingerprint)
    }

    private func png(_ pixel: [UInt8],width: Int = 1,height: Int = 1) throws -> Data {
        try ExportImages.png(Array(repeating: pixel,count: width*height).flatMap { $0 },width: width,height: height)
    }

}
