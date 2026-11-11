import WorldModel

package enum SpongeRecordWrite {
    package static func preserving(_ generated: NBT, from original: NBT, offset: SIMD3<Double>) throws -> NBT {
        guard original["Version"]?.integer == 3 else { return generated }
        guard case .compound(var fields) = generated else { throw WorldError.invalid("Invalid Sponge root") }
        let known: Set<String> = ["Id", "Pos", "Data"]
        fields["Entities"] = .list(
            type: 10,
            try JavaEntityRecords.preserving(generated["Entities"]?.items ?? [], from: original["Entities"]?.items ?? [], known: known, offset: offset) {
                wrapper, delta in
                guard case .compound(var data)? = wrapper["Data"], let id = wrapper["Id"], let position = wrapper["Pos"] else {
                    throw WorldError.invalid("Invalid Sponge entity record")
                }
                data["id"] = id
                data["Pos"] = position
                return try EntityTree.translated([.compound(data)], by: delta, dataVersion: original["DataVersion"]?.integer)[0]
            })
        if case .compound(var blocks)? = generated["Blocks"] {
            blocks["BlockEntities"] = .list(
                type: 10,
                try JavaEntityRecords.preserving(
                    blocks["BlockEntities"]?.items ?? [], from: original["Blocks"]?["BlockEntities"]?.items ?? [], known: known, offset: offset
                ) { wrapper, delta in
                    guard case .ints(let coordinates)? = wrapper["Pos"], coordinates.count == 3, let id = wrapper["Id"],
                        case .compound(var data)? = wrapper["Data"]
                    else { throw WorldError.invalid("Invalid Sponge block entity record") }
                    let point = SIMD3(Double(coordinates[0]), Double(coordinates[1]), Double(coordinates[2])) + delta
                    for (index, key) in ["x", "y", "z"].enumerated() {
                        guard let coordinate = Int32(exactly: point[index]) else { throw WorldError.invalid("Sponge record position is out of range") }
                        data[key] = .int(coordinate)
                    }
                    return .compound(["id": id, "Pos": .list(type: 6, [.double(point.x), .double(point.y), .double(point.z)]), "Data": .compound(data)])
                })
            fields["Blocks"] = .compound(blocks)
        }
        return .compound(fields)
    }
}
