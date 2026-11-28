package enum StructureFileFormat: String, CaseIterable, Sendable {
    case nbt, snbt, schem, litematic, mcstructure, schematic

    package init?(fileExtension: String) {
        self.init(rawValue: fileExtension.lowercased())
    }

    package var preservesOmittedBlocks: Bool {
        switch self {
        case .nbt, .snbt, .mcstructure: true
        case .schem, .litematic, .schematic: false
        }
    }
}
