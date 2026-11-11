import Analysis
import Concurrency
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class EntityPreviewScenario {
    let interaction: InteractionWorkflowScenario
    let projections: ProjectionSession
    let entities: [WorldEntity]
    let data: Data

    init(mode: DiagnosticMode = .normal) async throws {
        interaction = try await InteractionWorkflowScenario(mode: mode)
        let materials = try XCTUnwrap(interaction.editing.exportMaterials)
        let original = try XCTUnwrap(interaction.fixture.value.entities?.first)
        entities = try [SIMD2<Double>(37, 21), SIMD2(-127, -38)].map { angle in
            let nbt = EntityTransform.rotation(original, yaw: angle.x, pitch: angle.y)
            return try XCTUnwrap(WorldEntity.read(.list(type: 10, [nbt])).first)
        }
        data = interaction.data + (try NBTWriter.encode(.compound(["Entities": .list(type: 10, entities.map(\.data))])))
        projections = ProjectionSession(document: interaction.editing.document)
        projections.materials = materials
        projections.mode = .sides
    }

    func build() async throws -> [ProjectionSheet] {
        var sheets: [ProjectionSheet] = []
        for entity in entities {
            projections.showEntity(entity)
            await projections.waitUntilIdle()
            sheets.append(try XCTUnwrap(projections.sheet, projections.status))
        }
        return sheets
    }

    func verify(_ sheets: [ProjectionSheet]) async throws {
        XCTAssertEqual(sheets.count, 2)
        for sheet in sheets {
            XCTAssertEqual(sheet.views.map(\.geometry.projection), [.top, .north, .east, .bottom, .south, .west])
            for view in sheet.views {
                XCTAssertEqual(view.pixels.count, view.pixelWidth * view.pixelHeight * 4)
                XCTAssertEqual(view.depths.count, view.geometry.width * view.geometry.height)
                let alpha = stride(from: 3, to: view.pixels.count, by: 4).map { view.pixels[$0] }
                XCTAssertGreaterThan(alpha.filter { $0 > 0 }.count, 256)
                XCTAssertTrue(alpha.contains(0))
                XCTAssertTrue(view.depths.contains { $0 >= 0 })
            }
        }
        XCTAssertEqual(sheets.first?.views.map(\.pixels), sheets.last?.views.map(\.pixels))
        XCTAssertEqual(sheets.first?.views.map(\.depths), sheets.last?.views.map(\.depths))
        XCTAssertEqual(projections.images.count, 6)
        let column = try await interaction.editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.entities.map(\.data), interaction.fixture.value.entities)
        let status = await interaction.editing.document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.canUndo)
    }

    func finish() async {
        projections.cancel()
        await interaction.finish()
    }
}
