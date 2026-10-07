import Foundation

struct RecoveryPage: Codable, Sendable {
    let dataVersion: Int
    let page: SectionPage
    let objects: [BlockEntity]

    init(column: ChunkColumn,y: Int) {
        dataVersion = column.dataVersion
        page = column.sections[y] ?? SectionPage(y: y,palette: [BlockState.air],indices: [UInt16](repeating: 0,count: 4096))
        objects = column.blockEntities.filter { $0.position.section == y }
    }

    private init(dataVersion: Int,page: SectionPage,objects: [BlockEntity]) {
        self.dataVersion = dataVersion; self.page = page; self.objects = objects
    }

    func applying(_ patch: PagePatch?) -> Self {
        guard let patch else { return self }
        let removed = Set(patch.removedObjects)
        return Self(dataVersion: dataVersion,page: patch.page,objects: objects.filter { !removed.contains($0.position) }+(patch.addedObjects ?? []))
    }

    func validate(at address: PageAddress) throws {
        guard (1...Int(Int32.max)).contains(dataVersion),page.y == address.y,page.indices.count == 4096,!page.palette.isEmpty,page.palette.count <= 4096,
              page.indices.allSatisfy({ Int($0) < page.palette.count }),
              Set(objects.map(\.position)).count == objects.count,
              objects.allSatisfy({ $0.position.column == address.column && $0.position.section == address.y }) else {
            throw WorldError.invalid("Invalid original page in the editing draft")
        }
    }
}
