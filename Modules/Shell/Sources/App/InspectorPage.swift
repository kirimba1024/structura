import Foundation

enum InspectorPage: CaseIterable {
    case model,textures,info,position,rotation,shape
    var symbol: String {
        switch self {
        case .model: "cube"
        case .textures: "square.grid.2x2"
        case .info: "info.circle"
        case .position: "move.3d"
        case .rotation: "rotate.3d"
        case .shape: "selection.pin.in.out"
        }
    }
    var title: String {
        switch self {
        case .model: "3D preview"
        case .textures: "Original textures"
        case .info: "About this selection"
        case .position: "Position and rotation"
        case .rotation: "Rotation"
        case .shape: "Selected blocks"
        }
    }
    var detail: String {
        switch self {
        case .model: "Inspect the model. Drag to turn it; scroll or pinch to zoom. Preview controls do not change the saved object."
        case .textures: "Inspect the original texture images from the selected client and resource packs, without rendering the object from six sides."
        case .info: "Read a description, inspect appearance settings and open the Minecraft Wiki. Regions show their material counts here."
        case .position: "Set world coordinates and rotation. Scene tabs move along world axes; rings rotate. Each accepted edit can be undone."
        case .rotation: "Turn the selected contents around world X, Y or Z in 90° steps. Values show rotation relative to this preview. A/B above changes the selection bounds; scene arrows or Move move its contents."
        case .shape: "Choose which blocks inside the selection are affected. Analyze materials or preview cleanup, expansion and shrinking."
        }
    }
}
