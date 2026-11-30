import Editing

@MainActor func acceptPasteOptions(_ options: PasteOptions, for source: PasteOptionsSource, in editing: EditingSession) async throws {
    var input = editing.pasteOptionsInput(for: source)
    var options = options
    options.blocks = options.blocks ?? input.blocks
    options.creatures = options.creatures ?? input.creatures
    input.options = options
    try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget(for: source))
    await editing.waitForAction()
}
