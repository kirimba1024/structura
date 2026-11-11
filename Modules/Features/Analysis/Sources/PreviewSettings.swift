package struct PreviewSettings: Codable {
    package var shown = true
    package var mode: SelectionViewMode = SelectionViewMode.sides
    package var layers: ProjectionLayers = ProjectionLayers.ground
    package var coloring: ProjectionColoring = ProjectionColoring.families
    package init(
        shown: Bool = true, mode: SelectionViewMode = SelectionViewMode.sides, layers: ProjectionLayers = ProjectionLayers.ground,
        coloring: ProjectionColoring = ProjectionColoring.families
    ) {
        self.shown = shown
        self.mode = mode
        self.layers = layers
        self.coloring = coloring
    }
}
