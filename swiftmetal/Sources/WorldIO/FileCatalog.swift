import Foundation

struct FileReadIssue: Sendable,Equatable {
    let file: URL
    let message: String
    var description: String { file.lastPathComponent+": "+message }
}

struct FileCatalog<Item: Sendable>: Sendable {
    var items: [Item] = []
    var issues: [FileReadIssue] = []
}

extension FileCatalog where Item == URL {
    static func directory(_ directory: URL,keys: [URLResourceKey] = []) -> Self {
        do { return Self(items: try FileManager.default.contentsOfDirectory(at: directory,includingPropertiesForKeys: keys)) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
        catch { return Self(issues: [FileReadIssue(file: directory,message: error.localizedDescription)]) }
    }
}
