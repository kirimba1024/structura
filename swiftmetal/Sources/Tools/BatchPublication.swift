import Foundation

enum BatchPublication {
    static func generateTree(_ source: URL,to destination: URL,assets: URL,packs: [URL] = [],strict: Bool,set: ExportSet = .review) throws {
        let manager = FileManager.default,root = source.standardizedFileURL.resolvingSymlinksInPath(),target = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard !manager.fileExists(atPath: target.path),!target.path.hasPrefix(root.path+"/"),
              let files = manager.enumerator(at: root,includingPropertiesForKeys: [.isSymbolicLinkKey,.isRegularFileKey],options: .skipsHiddenFiles) else { throw WorldError.invalid("Choose a source folder and a new output folder outside it") }
        var inputs: [URL] = []
        for case let file as URL in files {
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey,.isRegularFileKey])
            guard values.isSymbolicLink != true else { throw WorldError.invalid("Batch trees cannot contain symbolic links") }
            if values.isRegularFile == true,StructureFormat.extensions.contains(file.pathExtension.lowercased()) {
                let resolved = file.standardizedFileURL.resolvingSymlinksInPath()
                guard resolved.path.hasPrefix(root.path+"/") else { throw WorldError.invalid("Structure path escaped the source folder") }
                inputs.append(resolved)
            }
            guard inputs.count <= 10000 else { throw WorldError.invalid("Batch tree exceeds 10,000 structures") }
        }
        guard !inputs.isEmpty else { throw WorldError.invalid("The source folder has no structures") }
        let materials = try MaterialLibrary.load(from: assets,packs: packs),stage = target.deletingLastPathComponent().appendingPathComponent(".structura-tree-"+UUID().uuidString)
        try manager.createDirectory(at: stage,withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }
        var failures: [[String: String]] = []
        for input in inputs.sorted(by: { $0.path < $1.path }) {
            try Task.checkCancellation()
            let relative = String(input.path.dropFirst(root.path.count+1)),output = stage.appendingPathComponent(relative+".assets")
            do {
                try manager.createDirectory(at: output.deletingLastPathComponent(),withIntermediateDirectories: true)
                try NativeExport.package(StructureFormat.read(input),materials: materials,to: output,original: input,strict: strict,set: set)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(["structure": relative,"reason": error.localizedDescription])
            }
        }
        let report: [String: Any] = ["structures": inputs.count,"published": inputs.count-failures.count,"failed": failures]
        try DurableFile.write(JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys]),to: stage.appendingPathComponent("tree-report.json"))
        try manager.moveItem(at: stage,to: target); try DurableFile.synchronize(target.deletingLastPathComponent(),directory: true)
        guard failures.isEmpty else { throw WorldError.invalid("\(failures.count) of \(inputs.count) structures failed; reasons are listed in tree-report.json") }
    }
}
