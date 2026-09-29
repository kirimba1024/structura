import Foundation

struct LaunchOptions: Sendable {
    var batch: BatchRequest?
    var world: URL?
    var assets: URL?
    var packs: [URL] = []
    var output: URL?
    var screenshot: URL?
    var cacheDirectory: URL? = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Structura/NativeTerrain")
    var draftDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Structura/Drafts")
    var radius = 256
    var farRadius = 1024
    var distanceGiven = false
    var cameraPitch: Double?
    var heightOffset: Double?
    var columns = 32
    var duration = 20.0
    var benchmark = false
    var smoke = false
    var stationary = false
    var editSmoke = false

    init(_ args: [String] = Array(CommandLine.arguments.dropFirst())) throws {
        if args.first == "--batch" { batch = try BatchRequest(Array(args.dropFirst())); return }
        var index = 0
        while index < args.count {
            let arg = args[index]; index += 1
            if arg == "--edit-smoke" { smoke = true; editSmoke = true; continue }
            if arg == "--benchmark" { benchmark = true; continue }
            if arg == "--no-cache" { cacheDirectory = nil; continue }
            if arg == "--smoke" { smoke = true; continue }
            if arg == "--stationary" { stationary = true; continue }
            if arg.hasPrefix("-NS") || arg == "-ApplePersistenceIgnoreState" { index += 1; continue }
            guard index < args.count else { throw WorldError.invalid("Missing value for \(arg)") }
            let value = args[index]; index += 1
            switch arg {
            case "--drafts": draftDirectory = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--cache": cacheDirectory = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--world": world = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--pack": packs.append(URL(fileURLWithPath: NSString(string: value).expandingTildeInPath))
            case "--assets": assets = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--output": output = URL(fileURLWithPath: value)
            case "--screenshot": screenshot = URL(fileURLWithPath: value)
            case "--pitch": guard let n = Double(value),n.isFinite,(-89...89).contains(n) else { throw WorldError.invalid("Pitch must be −89…89") }; cameraPitch = n
            case "--height-offset": guard let n = Double(value),n.isFinite,(-2048...2048).contains(n) else { throw WorldError.invalid("Height offset must be −2048…2048") }; heightOffset = n
            case "--far-radius": guard let n = Int(value), (16...2048).contains(n) else { throw WorldError.invalid("Far radius must be 16…2048") }; farRadius = n; distanceGiven = true
            case "--radius": guard let n = Int(value), (16...512).contains(n) else { throw WorldError.invalid("Radius must be 16…512") }; radius = n; distanceGiven = true
            case "--columns": guard let n = Int(value), (1...4096).contains(n) else { throw WorldError.invalid("Columns must be 1…4096") }; columns = n
            case "--duration": guard let n = Double(value), n.isFinite, (3...300).contains(n) else { throw WorldError.invalid("Duration must be 3…300 seconds") }; duration = n
            default: throw WorldError.invalid("Unknown option: \(arg)")
            }
        }
        if smoke && world == nil { throw WorldError.invalid("--smoke requires --world") }
        if smoke && benchmark { throw WorldError.invalid("Choose --smoke or --benchmark") }
    }

    func assetURL() -> URL {
        assets ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
    }
}
