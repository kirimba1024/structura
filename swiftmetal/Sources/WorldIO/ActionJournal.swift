import Foundation

actor ActionJournal {
    static let limit = 4 << 20
    nonisolated let file: URL

    init(directory: URL) { file = directory.appendingPathComponent("actions.jsonl") }

    func writePerformance(_ data: Data) {
        guard data.count <= 64 << 10,let text = String(data: data,encoding: .utf8) else { return }
        let target = file.deletingLastPathComponent().appendingPathComponent("performance.json")
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),withIntermediateDirectories: true)
            try data.write(to: target,options: .atomic)
            write(["kind": "performance","time": Date().ISO8601Format(),"report": text])
        } catch {}
    }

    func write(_ fields: [String: String]) {
        let manager = FileManager.default
        guard var line = try? JSONSerialization.data(withJSONObject: fields,options: [.sortedKeys]) else { return }
        line.append(10)
        do {
            try manager.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
            if let size = try? manager.attributesOfItem(atPath: file.path)[.size] as? Int,size+line.count > Self.limit {
                let previous = file.deletingLastPathComponent().appendingPathComponent("actions.1.jsonl")
                try? manager.removeItem(at: previous)
                try manager.moveItem(at: file,to: previous)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                try handle.seekToEnd(); try handle.write(contentsOf: line)
            } else { try line.write(to: file,options: .atomic) }
        } catch {}
    }
}
