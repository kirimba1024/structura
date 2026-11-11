import WorldModel

package enum IsolateSpace {
    package static let minimumSize = SIMD3(8, 8, 8)

    package static func empty(dataVersion: Int) -> BlockClipboard {
        BlockClipboard(
            dataVersion: dataVersion, size: minimumSize, palette: [.air],
            indices: Array(repeating: 0, count: minimumSize.x * minimumSize.y * minimumSize.z), objects: [])
    }

    package static func preparing(_ value: BlockClipboard) throws -> BlockClipboard {
        try value.validate()
        let size = SIMD3(max(value.size.x, minimumSize.x), max(value.size.y, minimumSize.y), max(value.size.z, minimumSize.z))
        guard size != value.size, size.x <= BlockClipboard.cellLimit / size.z / size.y else { return value }
        let entityOnly = value.isEntityOnly && value.objects.isEmpty
        var palette = value.palette
        let fill: UInt32
        if entityOnly {
            fill = BlockClipboard.omitted
        } else if let air = palette.firstIndex(of: .air) {
            fill = UInt32(air)
        } else {
            guard palette.count < 65536 else { return value }
            fill = UInt32(palette.count)
            palette.append(.air)
        }
        var indices = Array(repeating: fill, count: size.x * size.y * size.z)
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                let source = (y * value.size.z + z) * value.size.x
                let destination = (y * size.z + z) * size.x
                indices.replaceSubrange(destination..<destination + value.size.x, with: value.indices[source..<source + value.size.x])
            }
        }
        return BlockClipboard(
            dataVersion: value.dataVersion, size: size, palette: palette, indices: indices, objects: value.objects,
            entities: value.entities, entityScope: value.anchorScope)
    }
}
