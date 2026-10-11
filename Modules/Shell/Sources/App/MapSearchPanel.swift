import Maps
import DataUI
import PixelUI
import Meshing
import Minecraft
import Assets
import SwiftUI

struct MapSearchPanel: View {
    @Bindable var session: DocumentSession
    @State private var block = "minecraft:diamond_ore"
    @State private var tag = "minecraft:logs"
    @State private var entity = "minecraft:zombie"

    private var maps: MapSession { session.maps }

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { filters; Spacer(minLength: 0); summary }
                VStack(alignment: .leading,spacing: 6) { filters; summary }
            }
            if maps.blockFilter.family == .specific || maps.blockFilter.family == .tag || maps.creatureFamily == .specific {
                VStack(alignment: .leading,spacing: 6) {
                    if maps.blockFilter.family == .specific {
                        HStack(alignment: .top) {
                            ResourcePicker(identifier: $block,materials: session.editing?.exportMaterials,kind: "block")
                            Button("Show block") { maps.setBlockFilter(.init(family: .specific,value: block)) }.disabled(block.isEmpty)
                        }
                    }
                    if maps.blockFilter.family == .tag {
                        HStack {
                            TextField("Block tag, for example minecraft:logs",text: $tag).modifier(PixelTextFieldAppearance())
                                .onSubmit { maps.setBlockFilter(.init(family: .tag,value: tag)) }
                            Button("Show tag") { maps.setBlockFilter(.init(family: .tag,value: tag)) }.disabled(tag.isEmpty)
                        }
                    }
                    if maps.creatureFamily == .specific {
                        HStack(alignment: .top) {
                            ResourcePicker(identifier: $entity,materials: session.editing?.exportMaterials,kind: "entity")
                            Button("Show entity") { maps.creatureIdentifier = entity }
                        }
                    }
                }.frame(maxWidth: 620,alignment: .leading)
            }
        }.font(Appearance.note).buttonStyle(PixelButtonStyle()).frame(maxWidth: .infinity,alignment: .leading)
            .padding(.horizontal,8).padding(.bottom,8)
    }

    private var filters: some View {
        HStack(spacing: 6) {
            PixelPicker(title: "Find",selection: Binding(get: { maps.blockFilter.family },set: {
                maps.setBlockFilter(.init(family: $0,value: $0 == .specific ? block : $0 == .tag ? tag : ""))
            }),values: BlockFamily.allCases).frame(width: 174)
            PixelPicker(title: "Entities",selection: Binding(get: { maps.creatureFamily },set: {
                maps.creatureFamily = $0
                if $0 == .specific { maps.creatureIdentifier = entity }
                if $0 != .all { maps.creatures = .icons }
            }),values: CreatureFamily.allCases).frame(width: 240)
            Button("Clear") { maps.clearFilters() }
                .disabled(!maps.blockFilter.isActive && maps.creatureFamily == .all)
        }
    }

    private var summary: some View {
        Text(maps.blockFilter.isActive
             ? "Matches through terrain · loaded area · nearest per ray"
            : "Find in the loaded area · click an entity to inspect")
            .lineLimit(2).fixedSize(horizontal: false,vertical: true)
    }
}
