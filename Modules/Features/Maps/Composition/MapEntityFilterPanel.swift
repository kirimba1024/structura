import Maps
import DataUI
import PixelUI
import Minecraft
import SwiftUI

struct MapEntityFilterPanel: View {
    @Bindable var session: DocumentSession
    @State private var entity = "minecraft:zombie"
    private var maps: MapSession { session.maps }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 6) {
                PixelPicker(title: "Entities",selection: Binding(get: { maps.creatureFamily },set: {
                    maps.creatureFamily = $0
                    if $0 == .specific { maps.creatureIdentifier = entity }
                    if $0 != .all { maps.creatures = .icons }
                }),values: CreatureFamily.allCases).frame(width: 240)
                    .hoverHint("Entity filter\nChoose which entities are shown on the map. Terrain and the document stay unchanged.")
                IconActionButton("xmark",title: "Show all entities",detail: "Clear the entity filter and show every entity in the loaded area.",enabled: maps.creatureFamily != .all) { maps.clearEntityFilter() }.frame(width: 28)
                Spacer(minLength: 0)
            }
            if maps.creatureFamily == .specific {
                HStack(alignment: .top) {
                    ResourcePicker(identifier: $entity,materials: session.editing?.exportMaterials,kind: "entity")
                    IconActionButton("line.3.horizontal.decrease",title: "Show this entity type",detail: "Display only entities with this exact ID. Modded names keep their namespace; document data stays unchanged.") { maps.creatureIdentifier = entity }
                }.frame(maxWidth: 620,alignment: .leading)
            }
        }.font(Appearance.note).padding(.horizontal,8).padding(.bottom,8)
    }
}
