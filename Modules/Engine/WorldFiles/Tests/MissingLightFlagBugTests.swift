import Formats
import WorldFiles
import WorldModel
import XCTest

final class MissingLightFlagBugTests: XCTestCase {
    func testMissingNativeReadyFlagCannotMakeStaleSamplesKnown() throws {
        for sample in [UInt8(0), 255] {
            let value = NBT.compound(root(flag: nil, sample: sample))
            let column = try read(value, name: "missing-\(sample)", ready: false)
            XCTAssertNil(column.light)
            for y in [-16, 0, 16, 64, 80] {
                XCTAssertNil(column.savedLight(x: 0, y: y, z: 0))
            }
        }
    }

    func testExplicitNativeFlagsKeepValidDarkSeparateFromUnavailableLight() throws {
        for sample in [UInt8(0), 255] {
            for ready in [false, true] {
                let value = NBT.compound(root(flag: .byte(ready ? 1 : 0), sample: sample))
                let column = try read(value, name: "explicit-\(ready)-\(sample)", ready: ready)
                XCTAssertEqual(column.savedLight(x: 0, y: 0, z: 0), ready ? sample : nil)
                XCTAssertEqual(column.light == nil, !ready)
            }
        }
    }

    func testReadinessUsesNativeNumericBooleanConversion() throws {
        let flags: [(NBT, Bool)] = [
            (.byte(-1), true), (.byte(2), true), (.short(256), false), (.short(257), true),
            (.int(256), false), (.int(257), true), (.long(1 << 32), false), (.long((1 << 32) + 1), true),
            (.float(0.5), false), (.float(1.5), true), (.double(-0.5), true), (.double(256.5), false),
            (.string("true"), false), (.bytes(Data([1])), false), (.compound([:]), false),
        ]
        for (index, item) in flags.enumerated() {
            let (flag, ready) = item
            let column = try read(.compound(root(flag: flag, sample: 0x23)), name: "numeric-\(index)", ready: ready)
            XCTAssertEqual(column.light == nil, !ready, "Flag \(flag)")
            XCTAssertEqual(column.savedLight(x: 0, y: 0, z: 0), ready ? 0x23 : nil)
        }
    }

    func testReadyEmptyChannelsAndAirInheritanceUseTheSameFlag() throws {
        for flag in [NBT.byte(1), .byte(2)] {
            var fields = root(flag: flag, sample: 0)
            fields["sections"] = .list(type: 10, [section(y: 0), .compound(["Y": .byte(4), "SkyLight": .bytes(Data(repeating: 0x72, count: 2048))])])
            let column = try read(.compound(fields))
            XCTAssertEqual(column.savedLight(x: 0, y: 0, z: 0), 0)
            XCTAssertEqual(column.savedLight(x: 0, y: 32, z: 0), 0x20)
            XCTAssertEqual(column.savedLight(x: 1, y: 32, z: 0), 0x70)
            fields["sections"] = .list(type: 10, [section(y: 0)])
            let dark = try read(.compound(fields))
            XCTAssertEqual(dark.savedLight(x: 0, y: 0, z: 0), 0)
            XCTAssertEqual(dark.savedLight(x: 0, y: 32, z: 0), 0)
        }
    }

    func testLegacyLightPopulatedIsExplicitAndCannotAuthorizeModernLight() throws {
        for version in [1519, 1631, 1952, 3955] {
            for ready in [false, true] {
                var fields = root(flag: nil, sample: 0x23)
                fields["LightPopulated"] = .byte(ready ? 1 : 0)
                let legacy = version < 1911
                if legacy {
                    fields["Sections"] = .list(
                        type: 10,
                        [
                            .compound([
                                "Y": .byte(0), "Palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])]),
                                "SkyLight": .bytes(Data(repeating: 0x22, count: 2048)), "BlockLight": .bytes(Data(repeating: 0x33, count: 2048)),
                            ])
                        ])
                    fields["sections"] = nil
                    fields["Status"] = .string("fullchunk")
                }
                var value = NBT.compound(fields)
                if version < 3955 {
                    fields["DataVersion"] = nil
                    value = .compound(["DataVersion": .int(Int32(version)), "Level": .compound(fields)])
                }
                let column = try read(value)
                XCTAssertEqual(column.savedLight(x: 0, y: 0, z: 0), legacy && ready ? 0x23 : nil)
                if legacy {
                    fields["LightPopulated"] = nil
                    fields["isLightOn"] = .byte(1)
                    let wrongFlag = NBT.compound(["DataVersion": .int(Int32(version)), "Level": .compound(fields)])
                    XCTAssertNil(try read(wrongFlag).light)
                }
            }
        }
    }

    private func read(_ value: NBT, name: String? = nil, ready: Bool = false) throws -> ChunkColumn {
        let data = try NBTWriter.encode(value)
        if let name, let output = ProcessInfo.processInfo.environment["STRUCTURA_LIGHT_FLAG_PROBE"] {
            guard case .compound(var fields) = value else { throw WorldError.invalid("Expected a compound native light input") }
            fields["StructuraExpectedReady"] = .byte(ready ? 1 : 0)
            try NBTWriter.encode(.compound(fields)).write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".nbt"))
        }
        var reader = NBTReader(data)
        return try AnvilReader.column(reader.read(), address: .init(x: 0, z: 0), sourceBytes: data.count, fingerprint: 0)
    }

    private func root(flag: NBT?, sample: UInt8) -> NBTCompound {
        var fields = NBTCompound([
            "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0), "Status": .string("minecraft:full"),
            "sections": .list(type: 10, [section(y: 0, sample: sample)]),
        ])
        fields["isLightOn"] = flag
        return fields
    }

    private func section(y: Int8, sample: UInt8? = nil) -> NBT {
        var fields = NBTCompound([
            "Y": .byte(y), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
        ])
        if let sample {
            fields["SkyLight"] = .bytes(Data(repeating: sample >> 4 | sample & 0xf0, count: 2048))
            fields["BlockLight"] = .bytes(Data(repeating: sample << 4 | sample & 0x0f, count: 2048))
        }
        return .compound(fields)
    }
}
