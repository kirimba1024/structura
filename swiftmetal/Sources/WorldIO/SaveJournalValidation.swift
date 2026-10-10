import Foundation

extension SaveJournal {
    func validate(document: URL,isWorld: Bool,backups: URL,directory: URL? = nil) throws {
        let document = document.resolvingSymlinksInPath().standardizedFileURL
        let root = isWorld ? document : document.deletingLastPathComponent()
        let backup = URL(fileURLWithPath: self.backup).resolvingSymlinksInPath().standardizedFileURL
        let prefix = backups.resolvingSymlinksInPath().standardizedFileURL.path+"/"
        guard format == 1,self.document == document.path,self.root == root.path,self.isWorld == isWorld,
              backup.path.hasPrefix(prefix),directory == nil || backup.path == directory?.resolvingSymlinksInPath().standardizedFileURL.path,
              entries.count <= 4096,Set(entries.map(\.path)).count == entries.count,
              checkpoint == nil || checkpoint?.count == 32 else { throw WorldError.invalid("Save journal does not belong to this document") }
        for entry in entries {
            let parts = entry.path.split(separator: "/",omittingEmptySubsequences: false)
            guard !entry.path.isEmpty,!entry.path.hasPrefix("/"),!parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  isWorld || entry.path == document.lastPathComponent,
                  entry.before == nil || entry.before?.count == 32,entry.after == nil || entry.after?.count == 32 else {
                throw WorldError.invalid("Invalid save journal entry")
            }
        }
    }
}
