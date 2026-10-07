import Foundation

extension EditingSession {
    func createEntity(_ creation: EntityCreation,at position: SIMD3<Double>) {
        guard !busy,!fileBusy,preview == nil else { return }
        do {
            guard position.x.isFinite,position.y.isFinite,position.z.isFinite,
                  abs(position.x) <= 30_000_000,abs(position.z) <= 30_000_000,
                  position.y >= Double(height.minimum),position.y < Double(height.maximum) else {
                throw WorldError.invalid("Choose a position inside the document height and world border")
            }
            let point = BlockPosition(x: Int(floor(position.x)),y: Int(floor(position.y)),z: Int(floor(position.z)))
            if let documentBounds,!documentBounds.contains(point) { throw WorldError.invalid("Grow the structure before adding an entity outside its bounds") }
            let region = BlockSelection(point,point),immediate = brushModel.applyImmediately
            prepareClipboard("Adding \(creation.kind.rawValue.lowercased())",region: region) { source,_ in
                let entity = try creation.build(at: position-point.vector,dataVersion: source.dataVersion)
                return BlockClipboard(dataVersion: source.dataVersion,size: SIMD3(1,1,1),palette: [BlockState.air],indices: [BlockClipboard.omitted],objects: [],entities: [entity])
            } receive: { value in
                self.placement.stopStamping()
                self.submit(.edit(RegionEdit(selection: region,state: BlockState.air,clipboard: value,changesBlocks: false),label: "Add \(creation.kind.rawValue.lowercased())"),immediately: immediate)
            }
        } catch { fail(error) }
    }
}
