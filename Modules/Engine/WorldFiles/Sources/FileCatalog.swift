import Foundation
import Synchronization

package struct FileReadIssue: Sendable, Equatable {
    package let file: URL
    package let message: String
    package var description: String { file.lastPathComponent + ": " + message }
    package init(file: URL, message: String) {
        self.file = file
        self.message = message
    }
}

package struct CatalogFileAttributes: Sendable, Equatable {
    package static let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .attributeModificationDateKey, .fileIdentifierKey]
    package let size: Int?
    package let modified: Date?
    package let attributesModified: Date?
    package let fileIdentifier: UInt64?

    package init(_ values: URLResourceValues) {
        size = values.fileSize
        modified = values.contentModificationDate
        attributesModified = values.attributeModificationDate
        fileIdentifier = values.fileIdentifier
    }

    var canReuse: Bool { size != nil && modified != nil && attributesModified != nil && fileIdentifier != nil }
}

package struct FileCatalog<Item: Sendable>: Sendable {
    package var items: [Item] = []
    package var issues: [FileReadIssue] = []
    package var limited = false
    package init(items: [Item] = [], issues: [FileReadIssue] = []) {
        self.items = items
        self.issues = issues
    }
}

extension FileCatalog where Item == URL {
    package static func directory(_ directory: URL, limit: Int, check: () throws -> Void = {}) throws -> Self {
        try check()
        let root = directory.resolvingSymlinksInPath()
        do {
            do { _ = try FileManager.default.attributesOfItem(atPath: directory.path) } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
            { return Self() }
            guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                return Self(issues: [FileReadIssue(file: directory, message: "Expected a folder")])
            }
        } catch { return Self(issues: [FileReadIssue(file: directory, message: error.localizedDescription)]) }
        let failure = Mutex<FileReadIssue?>(nil)
        guard
            let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants],
                errorHandler: { file, error in
                    failure.withLock { $0 = FileReadIssue(file: file, message: error.localizedDescription) }
                    return false
                })
        else { return Self(issues: [FileReadIssue(file: directory, message: "Unable to read the folder")]) }
        var result = Self()
        while true {
            try check()
            guard let file = walker.nextObject() as? URL else { break }
            guard result.items.count < limit else {
                result.limited = true
                break
            }
            result.items.append(directory.appendingPathComponent(file.lastPathComponent, isDirectory: file.hasDirectoryPath))
        }
        try check()
        if let issue = failure.withLock({ $0 }) { result.issues.append(issue) }
        return result
    }
}
