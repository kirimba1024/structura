import Foundation

struct VirtualStructure: Sendable {
    let id = UUID()
    let value: BlockClipboard
    let name: String
    let origin: BlockPosition?
}

extension EditingSession {
    func showVirtual(_ value: BlockClipboard,name: String,origin: BlockPosition? = nil) {
        preview = nil
        retainClipboard(value)
        virtualStructure = VirtualStructure(value: value,name: name,origin: origin)
        projections.showVirtual(value)
    }

    func removeGround() {
        guard !busy,preview == nil else { return }
        let virtual = virtualStructure,request = selectionRequest
        guard virtual != nil || request != nil else { return }
        let thickness = groundWallThickness,guide = exportMaterials?.guide
        let name = virtual?.name ?? "Building",origin = virtual?.origin ?? request?.selection.lower
        fileAction("Separating building from ground…") {
            let source: BlockClipboard
            if let virtual { source = virtual.value }
            else if let request { source = try await self.document.readSelection(request).value }
            else { return }
            let result = try await self.files.runCancellable { check in
                try GroundSeparation.build(source,guide: guide,wallThickness: thickness,check: check)
            }
            if let virtual { guard self.virtualStructure?.id == virtual.id else { return } }
            else { guard self.selectionRequest == request else { return } }
            self.showVirtual(result.value,name: name,origin: origin)
            self.reportFile("Virtual copy: \(result.removed.formatted()) landscape blocks removed; \(result.preservedTerrain.formatted()) protected or isolated natural blocks kept. Inspect the result before placing it. The source world is unchanged.")
        }
    }
}
