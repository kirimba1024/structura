import Maps
import DataUI
import PixelUI
import Minecraft
import SwiftUI

struct MapEntityFilterPanel: View {
    @Bindable var session: DocumentSession
    @State private var entity = ""
    @State private var choosing = false
    private var maps: MapSession { session.maps }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MapEntityFilter.groups,id: \.self) { family in
                IconActionButton(symbol(family),title: family.rawValue,detail: "Show or hide this group on the map. Groups combine; every group selected shows all entities.",selected: maps.entityFilter.families.contains(family)) {
                    maps.entityFilter.toggle(family)
                    if !maps.entityFilter.isAll { maps.creatures = .icons }
                }
            }
            IconActionButton("cube.transparent",title: "Other entities",detail: "Show vehicles, effects, players, modded and unclassified entities. Their behaviour is not guessed.",selected: maps.entityFilter.others) {
                maps.entityFilter.others.toggle()
                if !maps.entityFilter.isAll { maps.creatures = .icons }
            }
            IconActionButton("scope",title: "Exact entity ID",detail: "Temporarily show one exact entity ID. Clear it to return to the selected groups.",selected: !maps.entityFilter.identifier.isEmpty) {
                entity = maps.entityFilter.identifier; choosing.toggle()
            }.hintPopover(isPresented: $choosing,arrowEdge: .bottom) {
                HStack(spacing: 4) {
                    ResourcePicker(identifier: $entity,materials: session.editing?.exportMaterials,kind: "entity")
                    IconActionButton("checkmark",title: "Use exact entity ID",detail: "Show only this ID, preserving its namespace.") { maps.entityFilter.identifier = entity; maps.creatures = .icons; choosing = false }
                    IconActionButton("xmark",title: "Clear exact ID",detail: "Return to the currently selected entity groups.") { maps.entityFilter.identifier = ""; entity = ""; choosing = false }
                }.padding(8).frame(width: 320).background(Appearance.paper)
            }
        }.fixedSize().font(Appearance.body)
    }

    private func symbol(_ family: CreatureFamily) -> String {
        switch family {
        case .hostile: "bolt.shield"
        case .passive: "hare"
        case .neutral: "pawprint"
        case .items: "shippingbox"
        default: "cube.transparent"
        }
    }
}
