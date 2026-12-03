import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import WorldFiles
import WorldModel

extension EditingSession {
    package func upgradeClipboard(accepting: @escaping @MainActor () -> Bool = { true }) {
        guard let clipboard else { return }
        if let restriction = JavaTranslation.upgradeRestriction(clipboard) {
            statusModel.fileMessage = restriction
            return
        }
        clipboardWillCopy?()
        let ticket = clipboardTicket
        let origin = clipboardOrigin
        let sourceSelection = copiedSelection
        let anchor = clipboardAnchor
        let options = pasteOptions
        let input = pasteOptionsInput(for: .clipboard)
        let hasPreparedOptions = preparedClipboardPaste != nil
        let allowed = allowedStates
        let materials = exportMaterials?.identity
        fileAction("Upgrading clipboard to Java \(MinecraftTarget.name)…", kind: .preparation) {
            let (upgraded, prepared) = try await self.files.runCancellable { check in
                try check()
                let upgraded = try JavaTranslation.upgrade(clipboard).value
                let prepared: PreparedClipboardPaste?
                if hasPreparedOptions {
                    let result = try input.prepare(
                        PlacementPlan(clipboard: upgraded, origin: .zero - anchor), anchor: anchor, followsCursor: true,
                        preservingEntityPosition: false, validatingPosition: false, allowed: allowed, check: check)
                    prepared = PreparedClipboardPaste(content: result.plan.content, anchor: result.anchor, input: input)
                } else {
                    prepared = nil
                }
                return (upgraded, prepared)
            }
            guard !self.retired, !Task.isCancelled, accepting() else { throw CancellationError() }
            guard self.clipboardTicket == ticket else {
                throw WorldError.invalid("The clipboard changed while upgrading. Its newer contents were kept; use Upgrade again if needed.")
            }
            guard self.pasteOptionsInput(for: .clipboard) == input else {
                throw WorldError.invalid("Paste options changed while upgrading. Your newer settings were kept; use Upgrade again if needed.")
            }
            guard !hasPreparedOptions || self.exportMaterials?.identity == materials else { throw CancellationError() }
            self.retainClipboard(upgraded, origin: origin, sourceSelection: sourceSelection)
            self.clipboardAnchor = anchor
            self.pasteOptions = options
            self.preparedClipboardPaste = prepared
            self.clipboardCopied?(upgraded, nil)
            self.statusModel.fileMessage = "Clipboard upgraded to Java \(MinecraftTarget.name)"
        }
    }
}
