import Analysis

@MainActor package protocol EditingPreferences: AnyObject {
    var recentMaterials: [String] { get set }
    var preview: PreviewSettings { get set }
}
