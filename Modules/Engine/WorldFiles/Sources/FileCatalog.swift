import Foundation

package struct FileReadIssue: Sendable, Equatable {
    package let file: URL
    package let message: String
    package var description: String { file.lastPathComponent + ": " + message }
    package init(file: URL, message: String) {
        self.file = file
        self.message = message
    }
}

package struct FileCatalog<Item: Sendable>: Sendable {
    package var items: [Item] = []
    package var issues: [FileReadIssue] = []
    package init(items: [Item] = [], issues: [FileReadIssue] = []) {
        self.items = items
        self.issues = issues
    }
}

extension FileCatalog where Item == URL {
    package static func directory(_ directory: URL, keys: [URLResourceKey] = []) -> Self {
        do { return Self(items: try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) } catch CocoaError
            .fileReadNoSuchFile
        { return Self() } catch { return Self(issues: [FileReadIssue(file: directory, message: error.localizedDescription)]) }
    }
}
