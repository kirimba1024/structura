import Editing
import PixelUI
import Meshing
import Minecraft
import WorldModel
import SwiftUI

struct PlacementSettings: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var showsTransformFields = true

    init(editing: EditingSession,showsTransformFields: Bool = true) { self.editing = editing; placing = editing.placement; self.showsTransformFields = showsTransformFields }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(editing.placementName).font(Appearance.body).lineLimit(1)
            if editing.preview?.placement?.clipboard.isEntityOnly == false || editing.isStamping {
                transforms
            }
            if editing.preview?.isPlacement == true || editing.isStamping {
                HStack(spacing: 12) {
                    PixelIconToggle("cube",title: "Place blocks",detail: "Include blocks and their saved data in this copy.",isOn: Binding(get: { editing.preview?.placement?.blocks ?? editing.placement.blocks },set: { editing.setPlacement(blocks: $0) }))
                        .disabled(editing.busy || !editing.placement.creatures).hoverHint("Blocks, including chests and other block data")
                    PixelIconToggle("pawprint",title: "Place entities",detail: "Include creatures, vehicles, dropped items and passengers in this copy.",isOn: Binding(get: { editing.preview?.placement?.creatures ?? editing.placement.creatures },set: { editing.setPlacement(creatures: $0) }))
                        .disabled(editing.busy || !editing.placement.blocks).hoverHint("Place entities\nInclude mobs, vehicles, dropped items, effects and their passengers in this copy.")
                }
            }
            if let plan = editing.preview?.placement,plan.source == nil {
                PastePlacementOptions(editing: editing)
            }
            if editing.isStamping {
                HStack {
                    Text("Duplicate").font(Appearance.body)
                    Spacer()
                    IconActionButton("checkmark",title:"Done",detail:"Stop repeated placement. Previously accepted copies stay in the document and can be undone.") { editing.placement.stopStamping(); editing.statusModel.message = "Duplication stopped" }
                }
                PixelIntegerField("Copy spacing",value: $placing.spacing,range: 1...512,detail: "Distance in blocks between repeated copies while dragging.").frame(width: 64)
                    .hoverHint("Copy spacing\nSet the distance in blocks between repeated copies while dragging.")
                Text((editing.pasteOptions.includeAir ? "Include air" : "Ignore air")+(editing.pasteOptions.filter.isEmpty ? " · No filter" : " · Filter: "+editing.pasteOptions.filter)).font(Appearance.note)
            } else {
                PixelIconToggle("cursorarrow.motionlines",title: "Follow cursor",detail: "Move the placement preview with the pointed surface. Turn off to keep a fixed destination.",isOn: $placing.followsCursor)
                if showsTransformFields { HStack {
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        if editing.preview?.placement?.clipboard.isEntityOnly == true {
                            TextField("",value: entityDestination(axis),format: .number.precision(.fractionLength(0...3))).modifier(PixelTextFieldAppearance(axis: axis.index,title: "Placement destination",detail: "Set the preview position. Press Return to accept this placement." )).onSubmit { editing.confirmPlacement() }
                        } else {
                            TextField("",value: destination(axis),formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance(axis: axis.index,title: "Placement destination",detail: "Set the preview position in whole blocks. Press Return to accept this placement." )).onSubmit { editing.confirmPlacement() }
                        }
                    }
                }.disabled(editing.busy) }
            }
        }
    }

    var transforms: some View {
        let unavailable = editing.preview?.isPlacement == true && !editing.isStamping && !editing.rotationAxes.contains(editing.transformAxis)
        return HStack(spacing: 4) {
            if showsTransformFields { PixelPicker(title: "",selection: $editing.transformAxis,values: BlockAxis.allCases).frame(width: 60)
                .hoverHint("Rotation axis\nChoose the axis for a quarter turn.")
            IconActionButton("rotate.right",title: "Rotate copy 90°",detail: "Turn the clipboard copy around the chosen axis.",disabledReason: unavailable ? "This copy cannot rotate around this axis" : nil) { editing.transform(mirror: false) } }
            PixelPicker(title: "",selection: $editing.mirrorAxis,values: BlockAxis.allCases).frame(width: 60)
                .hoverHint("Mirror axis\nChoose the axis to reflect the clipboard copy.")
            IconActionButton("arrow.left.and.right",title: "Mirror copy",detail: "Reflect the clipboard copy around the chosen axis.") { editing.transform(mirror: true) }
        }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy)
    }

    private func entityDestination(_ axis: BlockAxis) -> Binding<Double> {
        Binding { editing.preview?.placement?.position[axis.index] ?? 0 } set: { value in
            editing.setPlacementCoordinate(axis,to: value)
        }
    }

    private func destination(_ axis: BlockAxis) -> Binding<Int> {
        Binding {
            let p = editing.preview?.selection.lower ?? BlockPosition.zero
            return p[axis]
        } set: { value in
            editing.setPlacementCoordinate(axis,to: Double(value))
        }
    }
}

extension Formatter {
    @MainActor static let blockCoordinate: NumberFormatter = {
        let value = NumberFormatter()
        value.numberStyle = .decimal; value.usesGroupingSeparator = false
        value.minimum = NSNumber(value: WorldLimits.horizontal.lowerBound); value.maximum = NSNumber(value: WorldLimits.horizontal.upperBound)
        return value
    }()
}


private struct PastePlacementOptions: View {
    @Bindable var editing: EditingSession
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(editing.pasteOptions.summary).font(Appearance.note).lineLimit(2)
                .frame(height: 28,alignment: .topLeading).hoverHint("Current paste options\n"+editing.pasteOptions.summary)
            HStack(spacing: 4) {
                PixelIconToggle("square.dashed",title: "Include air",detail: "Clear destination blocks where the copied area contains air.",isOn: Binding(get: { editing.preview?.placement?.includeAir ?? editing.pasteOptions.includeAir },set: { value in
                    var options = editing.pasteOptions; options.includeAir = value
                    do { try editing.updatePasteOptions(options) } catch { editing.fail(error) }
                })).disabled(editing.preview?.placement?.blocks != true)
                Spacer(minLength: 0)
                IconActionButton("slider.horizontal.3",title:"Paste options…",detail:"Open placement options for the current copy. Opening the form does not accept the placement.") { shown = true }
                    .hintPopover(isPresented: $shown) { PasteOptionsEditor(editing: editing) { shown = false } }
                Button { editing.resetPasteOptions() } label: { Image(systemName: "arrow.counterclockwise") }
                    .frame(width: 28).accessibilityLabel("Reset paste options")
                    .hoverHint("Reset paste options\nRestore one complete copy, include air and both content types. The preview keeps its position and rotation.")
            }.disabled(editing.busy || editing.fileBusy)
        }
    }
}
