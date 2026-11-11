import XCTest

@testable import WorldModel

package final class SectionIndicesTests: XCTestCase {
    package func testAllWidthsAndWordBoundariesPreserveEveryIndex() {
        for bits in 1...16 {
            let maximum = (1 << bits) - 1
            for count in [1, 17, 63, 65, 4096, 4097] {
                let values = (0..<count).map { UInt16(($0 * 149 + maximum) % maximum) } + [UInt16(maximum)]
                let compact = SectionIndices(values)
                XCTAssertEqual(Array(compact), values)
                XCTAssertLessThanOrEqual(compact.byteCount, (values.count * bits + 63) / 64 * 8)
                XCTAssertEqual(Array(compact.reversed()), values.reversed())
            }
        }
    }

    package func testUniformSectionsUseNoIndexBufferAndKeepNonzeroIndex() {
        for value: UInt16 in [0, 7, .max] {
            let compact = SectionIndices([UInt16](repeating: value, count: 4096))
            XCTAssertEqual(compact.byteCount, 0)
            XCTAssertEqual(compact.count, 4096)
            XCTAssertTrue(compact.allSatisfy { $0 == value })
        }
        XCTAssertTrue(SectionIndices([]).isEmpty)
    }

    package func testLegacyArrayEncodingAndInvalidIndicesRemainVisibleToValidation() throws {
        let values: [UInt16] = [0, 1, 65535, 4]
        let encoded = try JSONEncoder().encode(SectionIndices(values))
        XCTAssertEqual(try JSONDecoder().decode([UInt16].self, from: encoded), values)
        XCTAssertEqual(Array(try JSONDecoder().decode(SectionIndices.self, from: encoded)), values)
        XCTAssertThrowsError(try JSONDecoder().decode(SectionIndices.self, from: Data("[65536]".utf8)))
        let page = SectionPage(y: -4, palette: [.air], indices: values)
        let restored = try JSONDecoder().decode(SectionPage.self, from: JSONEncoder().encode(page))
        XCTAssertEqual(restored, page)
        XCTAssertEqual(restored.indices[2], 65535)
    }

    package func testCopiedSectionsShareValuesWithoutChangingTheOriginalAfterEditing() {
        let original = SectionPage(y: 0, palette: [.air], indices: [UInt16](repeating: 0, count: 4096))
        var values = Array(original.indices)
        values[255] = 1
        let edited = SectionPage(y: 0, palette: [.air, .omitted], indices: values)
        XCTAssertEqual(original.indices[255], 0)
        XCTAssertEqual(edited.indices[255], 1)
        XCTAssertEqual(edited.indices.byteCount, 512)
    }

    package func testPackedDataKeepsCountsUniformValuesAndEveryWordBoundary() throws {
        let uniforms = [
            SectionIndices([]), SectionIndices([0]), SectionIndices([1]), SectionIndices([.max]),
            SectionIndices(Array(repeating: 0, count: 4096)), SectionIndices(Array(repeating: .max, count: 4096)),
        ]
        XCTAssertEqual(Set(uniforms.map(\.packedData)).count, uniforms.count)
        XCTAssertTrue(uniforms.allSatisfy { $0.packedData.count == 24 })
        XCTAssertEqual(
            Array(SectionIndices([7]).packedData.prefix(24)),
            [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0])
        for bits in 1...16 {
            let maximum = UInt16((1 << bits) - 1)
            let values = (0..<4096).map { UInt16($0 % 2) * maximum }
            let original = SectionIndices(values)
            let data = original.packedData
            XCTAssertEqual(data.count, 24 + original.byteCount)
            let restored = try JSONDecoder().decode(SectionIndices.self, from: JSONEncoder().encode(original))
            XCTAssertEqual(restored.packedData, data)
            for index in [0, 63, 64, 2047, 4095] {
                var edited = values
                edited[index] ^= maximum
                XCTAssertNotEqual(SectionIndices(edited).packedData, data)
            }
        }
    }
}
