import Minecraft
import WorldModel

package enum JigsawProfile {
    package static let minecraft = MinecraftTarget.name
    package static let dataVersion = MinecraftTarget.dataVersion
    package static let packFormat = 48
    package static let javaMajor = 21

    package static func validate() throws {
        guard minecraft == "1.21.1" else {
            throw WorldError.invalid("The jigsaw editor profile supports Minecraft 1.21.1; update its format profile before exporting another version")
        }
    }
}
