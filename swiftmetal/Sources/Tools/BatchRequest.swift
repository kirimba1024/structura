import Foundation

enum BatchCommand: String, Sendable {
    case convert,analyze,distance,fill,replace,dilate,erode,export,publish
    case setNBT = "set-nbt"
    case recoverDraft = "recover-draft"
    case generate,prepare,largest,cleanup,trim,components
    case generateTree = "generate-tree"
}

struct BatchRequest: Sendable {
    let command: BatchCommand
    let input: URL
    let output: URL
    let assets: URL?
    let packs: [URL]
    let selection: BlockSelection?
    let state: BlockState
    let matching: BlockState?
    let radius: Int
    let connectivity: Int
    let minimumPart: Int
    let maximumParts: Int
    let strict: Bool
    let sourceDataVersion: Int?
    let targetDataVersion: Int?
    let region: String?
    let paletteIndex: Int
    let nbtPath: String?
    let nbtValue: String?
    let exportSet: ExportSet

    init(_ args: [String]) throws {
        guard let first = args.first,let command = BatchCommand(rawValue: first) else { throw WorldError.invalid("Batch command: convert, analyze, distance, fill, replace, dilate, erode, export, publish. Required: --input PATH --output PATH. Options: --selection x,y,z:x,y,z --block STATE --from STATE --radius 1…32 --assets JAR --allow-loss --source-data-version N --region NAME --palette N") }
        var fields: [String: String] = [:],strict = true,index = 1,packPaths: [String] = []
        let options: Set<String> = ["--input","--output","--assets","--selection","--block","--from","--radius","--source-data-version","--region","--palette","--nbt-path","--nbt-value","--connectivity","--minimum-part","--maximum-parts","--target-data-version","--formats"]
        while index < args.count {
            let key = args[index]; index += 1
            if key == "--allow-loss" { strict = false; continue }
            if key == "--pack",index < args.count,packPaths.count < 8 { packPaths.append(args[index]); index += 1; continue }
            guard options.contains(key),fields[key] == nil,index < args.count else { throw WorldError.invalid("Invalid or repeated batch option: \(key)") }
            fields[key] = args[index]; index += 1
        }
        func url(_ value: String) -> URL { URL(fileURLWithPath: NSString(string: value).expandingTildeInPath) }
        guard let input = fields["--input"],let output = fields["--output"] else { throw WorldError.invalid("Batch operations require --input and --output") }
        self.command = command; self.input = url(input); self.output = url(output); assets = fields["--assets"].map(url)
        packs = packPaths.map(url)
        nbtPath = fields["--nbt-path"]; nbtValue = fields["--nbt-value"]
        if command == .setNBT && (nbtPath == nil || nbtValue == nil) { throw WorldError.invalid("set-nbt requires --nbt-path and --nbt-value (typed SNBT)") }
        self.strict = strict; state = try BlockCatalog.resolve(fields["--block"] ?? "minecraft:stone")
        matching = try fields["--from"].map { try BlockState(identifier: $0) }
        if command == .replace && matching == nil { throw WorldError.invalid("Replace requires --from STATE") }
        guard let radius = Int(fields["--radius"] ?? "1"),(1...32).contains(radius),let palette = Int(fields["--palette"] ?? "0"),palette >= 0 else { throw WorldError.invalid("Invalid radius or palette index") }
        guard let connectivity = Int(fields["--connectivity"] ?? "26"),[6,26].contains(connectivity),
              let minimumPart = Int(fields["--minimum-part"] ?? "8"),minimumPart > 0,
              let maximumParts = Int(fields["--maximum-parts"] ?? String(Int.max)),maximumParts > 0 else { throw WorldError.invalid("Invalid component filter") }
        self.connectivity = connectivity; self.minimumPart = minimumPart; self.maximumParts = maximumParts
        guard let exportSet = fields["--formats"].map({ ExportSet(rawValue: $0) }) ?? (command == .export ? .complete : .review) else {
            throw WorldError.invalid("--formats is review (USDZ, renders, projections and metrics) or complete (adds OBJ, STL, GLB, USD, VOX, views and plans)")
        }
        self.exportSet = exportSet
        self.radius = radius; paletteIndex = palette; region = fields["--region"]
        if let text = fields["--target-data-version"] {
            guard text == "3955",command == .convert else { throw WorldError.invalid("--target-data-version 3955 is supported by convert") }
            targetDataVersion = 3955
        } else { targetDataVersion = nil }
        if let text = fields["--source-data-version"] {
            guard let version = Int(text),(1...Int(Int32.max)).contains(version) else { throw WorldError.invalid("Invalid source DataVersion") }
            sourceDataVersion = version
        } else { sourceDataVersion = nil }
        if let text = fields["--selection"] {
            let corners = text.split(separator: ":",omittingEmptySubsequences: false)
            guard corners.count == 2 else { throw WorldError.invalid("Selection needs x,y,z:x,y,z") }
            let points = try corners.map { corner -> BlockPosition in
                let values = corner.split(separator: ",",omittingEmptySubsequences: false).compactMap { Int($0) }
                guard values.count == 3,values.allSatisfy({ (-30_000_000...30_000_000).contains($0) }) else { throw WorldError.invalid("Invalid selection coordinates") }
                return BlockPosition(x: values[0],y: values[1],z: values[2])
            }
            let selection = BlockSelection(points[0],points[1]); try selection.validateEdit(); self.selection = selection
        } else { selection = nil }
    }
}
