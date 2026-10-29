import Foundation

enum InspectorPage: CaseIterable {
    case model,textures,info,analysis,cleanup
    var symbol: String {
        switch self {
        case .model: "cube"
        case .textures: "square.grid.2x2"
        case .info: "info.circle"
        case .analysis: "chart.bar"
        case .cleanup: "wand.and.stars"
        }
    }
    var title: String {
        switch self {
        case .model: "3D preview"
        case .textures: "Original textures"
        case .info: "About this selection"
        case .analysis: "Detailed analysis"
        case .cleanup: "Structure cleanup"
        }
    }
    var detail: String {
        switch self {
        case .model: "Inspect the model. Drag to turn it; scroll or pinch to zoom. Preview controls do not change the saved object."
        case .textures: "Inspect the original texture images from the selected client and resource packs, without rendering the object from six sides."
        case .info: "Read a description, inspect appearance settings and open the Minecraft Wiki. Regions show their material counts here."
        case .analysis: "Inspect material counts, connected parts and enclosed spaces. Analysis never changes blocks."
        case .cleanup: "Process this isolated structure: remove unwanted parts, prepare a clean copy or reshape its occupied blocks. Review the preview before Apply."
        }
    }
}
