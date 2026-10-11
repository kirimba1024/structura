import WorldModel
import Foundation

struct MapSurfaceSamples: Codable,Equatable,Sendable,RandomAccessCollection {
    private enum CodingKeys: String,CodingKey { case palette,cells }
    private let palette: [MapSurfaceSample]
    private let cells: [UInt16]
    var startIndex: Int { cells.startIndex }
    var endIndex: Int { cells.endIndex }
    subscript(index: Int) -> MapSurfaceSample { palette[Int(cells[index])] }
    var byteCount: Int {
        cells.count*2+palette.reduce(0) { $0+64+$1.biome.utf8.count+$1.states.reduce(0) { $0+64+$1.identifier.utf8.count } }
    }

    func textureIndices(_ builder: inout MapTextureBuilder) throws -> [UInt16] {
        let indices = try palette.map { sample in
            try builder.index(sample.states.map { MapTileKey(state: $0,biome: sample.biome) })
        }
        return cells.map { indices[Int($0)] }
    }

    init(_ values: [MapSurfaceSample]) {
        precondition(values.count <= 256)
        var palette: [MapSurfaceSample] = [],cells: [UInt16] = [],ids: [MapSurfaceSample: UInt16] = [:]
        for value in values {
            let index: UInt16
            if let existing = ids[value] { index = existing }
            else { index = UInt16(palette.count); ids[value] = index; palette.append(value) }
            cells.append(index)
        }
        self.palette = palette
        self.cells = cells
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode([MapSurfaceSample].self) {
            guard legacy.count <= 256 else { throw WorldError.invalid("Invalid surface sample count") }
            self.init(legacy)
            return
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let palette = try fields.decode([MapSurfaceSample].self,forKey: .palette)
        let cells = try fields.decode([UInt16].self,forKey: .cells)
        guard palette.count <= 256,cells.count <= 256,cells.allSatisfy({ Int($0) < palette.count }) else {
            throw WorldError.invalid("Invalid surface sample palette")
        }
        self.init(palette: palette,cells: cells)
    }

    private init(palette: [MapSurfaceSample],cells: [UInt16]) { self.palette = palette; self.cells = cells }
}
