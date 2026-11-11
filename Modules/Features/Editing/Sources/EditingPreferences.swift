import Analysis

@MainActor package protocol EditingPreferences: AnyObject {
    var applyMode: EditingApplyMode { get }
    var recentMaterials: [String] { get set }
    var preview: PreviewSettings { get set }
}
