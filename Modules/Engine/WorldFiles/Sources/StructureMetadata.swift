import Foundation
import WorldModel

package enum StructureOutput {
    case document, game
}

package enum StructureMetadata {
    private static let retiredKeys = ["StructuraImportedHistory", "StructuraLegacyProject", "StructuraRecoveryNotice", "StructuraSource"]

    package static func applying(to root: NBT, origin: BlockPosition?, output: StructureOutput) -> NBT {
        guard case .compound(var fields) = root else { return root }
        for key in retiredKeys { fields[key] = nil }
        if output == .game {
            fields["StructuraOrigin"] = nil
        } else if let origin {
            fields["StructuraOrigin"] = .ints([Int32(origin.x), Int32(origin.y), Int32(origin.z)])
        }
        return .compound(fields)
    }
}
