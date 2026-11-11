package enum StructureFileFormat: String, CaseIterable, Sendable {
    case nbt, snbt, schem, litematic, mcstructure, schematic

    package init?(fileExtension: String) {
        self.init(rawValue: fileExtension.lowercased())
    }
}
