import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

package enum BatchCommand: String, CaseIterable, Sendable {
    case convert, analyze, distance, fill, replace, dilate, erode, export
    case setNBT = "set-nbt"
    case recoverDraft = "recover-draft"
    case prepare, largest, cleanup, trim, components
    case ground = "generate-ground"
    case dome = "generate-dome"

    fileprivate var options: Set<String> {
        let files: Set<String> = ["--input", "--output"]
        let source: Set<String> = ["--selection", "--region", "--palette"]
        switch self {
        case .recoverDraft: return files
        case .convert: return files.union(["--region", "--palette", "--allow-loss", "--source-data-version", "--target-data-version"])
        case .analyze: return files.union(source).union(["--assets", "--pack"])
        case .export: return files.union(source).union(["--assets", "--pack", "--allow-loss"])
        case .fill: return files.union(source).union(["--block"])
        case .replace: return files.union(source).union(["--block", "--from"])
        case .dilate: return files.union(source).union(["--block", "--radius"])
        case .erode: return files.union(source).union(["--radius"])
        case .largest: return files.union(source).union(["--connectivity"])
        case .components: return files.union(source).union(["--connectivity", "--minimum-part", "--maximum-parts"])
        case .setNBT: return files.union(source).union(["--nbt-path", "--nbt-value"])
        case .distance, .prepare, .cleanup, .trim: return files.union(source)
        case .ground:
            return files.union(source).union([
                "--seed", "--depth", "--rim", "--bulge", "--soil", "--clearance", "--glass-thickness", "--glass-layers", "--glass-gap",
            ])
        case .dome: return files.union(source).union(["--seed", "--depth", "--rim", "--clearance", "--glass-thickness", "--glass-layers", "--glass-gap"])
        }
    }
}

package struct BatchRequest: Sendable {
    package let command: BatchCommand
    package let input: URL
    package let output: URL
    package let assets: URL?
    package let packs: [URL]
    package let selection: BlockSelection?
    package let state: BlockState
    package let matching: BlockState?
    package let radius: Int
    package let connectivity: Int
    package let minimumPart: Int
    package let maximumParts: Int
    package let strict: Bool
    package let sourceDataVersion: Int?
    package let targetDataVersion: Int?
    package let region: String?
    package let paletteIndex: Int?
    package let nbtPath: String?
    package let nbtValue: String?
    package let generationProfile: GenerationProfile
    package let seed: Int

    package init(_ args: [String]) throws {
        guard let first = args.first, let command = BatchCommand(rawValue: first) else {
            throw WorldError.invalid(
                "Batch command: " + BatchCommand.allCases.map(\.rawValue).joined(separator: ", ")
                    + ". Required: --input PATH --output PATH. Options: --selection x,y,z:x,y,z --block STATE --from STATE --radius 1…32 --assets JAR --allow-loss --source-data-version N --region NAME --palette N"
            )
        }
        var fields: [String: String] = [:]
        var strict = true
        var index = 1
        var packPaths: [String] = []
        let options = command.options
        while index < args.count {
            let key = args[index]
            index += 1
            guard options.contains(key) else { throw WorldError.invalid("Option \(key) does not apply to \(command.rawValue)") }
            if key == "--allow-loss" {
                guard strict else { throw WorldError.invalid("Repeated batch option: \(key)") }
                strict = false
                continue
            }
            if key == "--pack" {
                guard index < args.count, packPaths.count < 8 else { throw WorldError.invalid("Use at most eight --pack paths") }
                packPaths.append(args[index])
                index += 1
                continue
            }
            guard options.contains(key), fields[key] == nil, index < args.count else { throw WorldError.invalid("Invalid or repeated batch option: \(key)") }
            fields[key] = args[index]
            index += 1
        }
        func url(_ value: String) -> URL { URL(fileURLWithPath: NSString(string: value).expandingTildeInPath) }
        guard let input = fields["--input"], let output = fields["--output"] else { throw WorldError.invalid("Batch operations require --input and --output") }
        self.command = command
        self.input = url(input)
        self.output = url(output)
        assets = fields["--assets"].map(url)
        packs = packPaths.map(url)
        if command == .analyze, !packs.isEmpty, assets == nil { throw WorldError.invalid("Analyze with --pack requires --assets") }
        nbtPath = fields["--nbt-path"]
        nbtValue = fields["--nbt-value"]
        if command == .setNBT && (nbtPath == nil || nbtValue == nil) { throw WorldError.invalid("set-nbt requires --nbt-path and --nbt-value (typed SNBT)") }
        self.strict = strict
        state = try BlockCatalog.resolve(fields["--block"] ?? "minecraft:stone")
        matching = try fields["--from"].map { try BlockState(identifier: $0) }
        if command == .replace && matching == nil { throw WorldError.invalid("Replace requires --from STATE") }
        guard let radius = Int(fields["--radius"] ?? "1"), (1...32).contains(radius), let palette = Int(fields["--palette"] ?? "0"), palette >= 0 else {
            throw WorldError.invalid("Invalid radius or palette index")
        }
        guard let connectivity = Int(fields["--connectivity"] ?? "26"), [6, 26].contains(connectivity),
            let minimumPart = Int(fields["--minimum-part"] ?? "8"), minimumPart > 0,
            let maximumParts = Int(fields["--maximum-parts"] ?? String(Int.max)), maximumParts > 0
        else { throw WorldError.invalid("Invalid component filter") }
        self.connectivity = connectivity
        self.minimumPart = minimumPart
        self.maximumParts = maximumParts
        self.radius = radius
        func generationInteger(_ key: String, _ fallback: Int) throws -> Int {
            guard let value = Int(fields[key] ?? String(fallback)) else { throw WorldError.invalid("Invalid generation option: \(key)") }
            return value
        }
        var profile = GenerationProfile()
        profile.depth = try generationInteger("--depth", profile.depth)
        profile.rim = try generationInteger("--rim", profile.rim)
        profile.bulge = try generationInteger("--bulge", profile.bulge)
        profile.soil = try generationInteger("--soil", profile.soil)
        profile.clearance = try generationInteger("--clearance", profile.clearance)
        profile.glassThickness = try generationInteger("--glass-thickness", profile.glassThickness)
        profile.glassLayers = try generationInteger("--glass-layers", profile.glassLayers)
        profile.glassGap = try generationInteger("--glass-gap", profile.glassGap)
        try profile.validate()
        generationProfile = profile
        seed = try generationInteger("--seed", 0)
        paletteIndex = fields["--palette"] == nil ? nil : palette
        region = fields["--region"]
        if let text = fields["--target-data-version"] {
            guard text == String(MinecraftTarget.dataVersion), command == .convert else {
                throw WorldError.invalid("--target-data-version \(MinecraftTarget.dataVersion) is supported by convert")
            }
            targetDataVersion = MinecraftTarget.dataVersion
        } else {
            targetDataVersion = nil
        }
        if let text = fields["--source-data-version"] {
            guard let version = Int(text), (1...Int(Int32.max)).contains(version) else { throw WorldError.invalid("Invalid source DataVersion") }
            sourceDataVersion = version
        } else {
            sourceDataVersion = nil
        }
        if let text = fields["--selection"] {
            let corners = text.split(separator: ":", omittingEmptySubsequences: false)
            guard corners.count == 2 else { throw WorldError.invalid("Selection needs x,y,z:x,y,z") }
            let points = try corners.map { corner -> BlockPosition in
                let fields = corner.split(separator: ",", omittingEmptySubsequences: false)
                guard fields.count == 3 else { throw WorldError.invalid("Selection needs exactly three coordinates per corner") }
                let values = try fields.map { text in
                    guard let value = Int(text), WorldLimits.horizontal.contains(value) else { throw WorldError.invalid("Invalid selection coordinates") }
                    return value
                }
                return BlockPosition(x: values[0], y: values[1], z: values[2])
            }
            let selection = BlockSelection(points[0], points[1])
            try selection.validateEdit()
            self.selection = selection
        } else {
            selection = nil
        }
    }
}
