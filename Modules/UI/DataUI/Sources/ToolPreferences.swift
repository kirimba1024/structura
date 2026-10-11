import Analysis

package enum ExportKind { case structure, model }

@MainActor package protocol ToolPreferences: AnyObject {
    var recentMaterials: [String] { get set }
    var preview: PreviewSettings { get set }
    func exportFormat(_ kind: ExportKind) -> String?
    func rememberExport(_ format: String, kind: ExportKind)
}
