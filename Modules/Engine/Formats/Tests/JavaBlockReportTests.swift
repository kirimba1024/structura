import Formats
import Foundation
import WorldModel
import XCTest

final class JavaBlockReportTests: XCTestCase {
    private struct Report: Decodable {
        struct Definition: Decodable {
            let defaults: [String:String]
            let properties: [String:[String]]
        }
        let version: String
        let dataVersion: Int
        let blocks: [String:Definition]
    }

    func testCurrentCatalogAndVersionRegistryMatchEveryNameDefaultAndPropertyInMojangsReport() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "java-1.21.1-blocks",withExtension: "json",subdirectory: "Fixtures"))
        let report = try JSONDecoder().decode(Report.self,from: Data(contentsOf: file))
        let catalog = try BlockCatalog.shared.get()
        XCTAssertEqual(catalog.version,report.version); XCTAssertEqual(catalog.dataVersion,report.dataVersion)
        XCTAssertEqual(Set(catalog.blocks.keys),Set(report.blocks.keys))
        XCTAssertEqual(try JavaBlockRegistry.names(dataVersion: report.dataVersion),Set(report.blocks.keys))
        for name in report.blocks.keys.sorted() {
            let expected = try XCTUnwrap(report.blocks[name]),actual = try XCTUnwrap(catalog.blocks[name],name)
            XCTAssertEqual(actual.defaults,expected.defaults,name)
            XCTAssertEqual(try catalog.state(name).properties,expected.defaults,name)
            XCTAssertEqual(Set(actual.properties.keys),Set(expected.properties.keys),name)
            for (property,values) in expected.properties {
                XCTAssertEqual(Set(actual.properties[property] ?? []),Set(values),name+"["+property+"]")
                for value in values {
                    let state = try catalog.state(name+"["+property+"="+value+"]")
                    var properties = expected.defaults; properties[property] = value
                    XCTAssertEqual(state.properties,properties,state.identifier)
                }
            }
        }
        XCTAssertThrowsError(try catalog.state("minecraft:oak_log[axis=invalid]"))
        XCTAssertThrowsError(try catalog.state("minecraft:stone[oracle_invalid=0]"))
    }
}
