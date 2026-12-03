import Document
import Foundation
import Voxel
import WorldModel

package struct PasteOptionsInput: Equatable, Sendable {
    package struct Transform: Equatable, Sendable {
        package let axis: BlockAxis
        package let mirror: Bool
        package init(axis: BlockAxis, mirror: Bool) {
            self.axis = axis
            self.mirror = mirror
        }
    }
    package var options: PasteOptions
    package var spacing: Int
    package var rotationAxis: BlockAxis
    package var mirrorAxis: BlockAxis
    package var transforms: [Transform] = []
    package var blocks: Bool {
        get { options.blocks ?? true }
        set { options.blocks = newValue }
    }
    package var creatures: Bool {
        get { options.creatures ?? true }
        set { options.creatures = newValue }
    }

    func prepare(
        _ original: PlacementPlan, anchor originalAnchor: BlockPosition, followsCursor: Bool, preservingEntityPosition: Bool,
        validatingPosition: Bool, allowed: [String: [String: Set<String>]], check: @Sendable () throws -> Void
    ) throws -> (plan: PlacementPlan, stamp: StampPlacement, anchor: BlockPosition) {
        var plan = try options.applying(to: original, validatingPosition: false)
        var anchor = originalAnchor
        for step in transforms {
            try check()
            let transform = BlockTransform(axis: step.axis, mirror: step.mirror, allowLoss: !step.mirror)
            let nextAnchor = transform.point(anchor, size: plan.clipboard.size)
            plan = try plan.transformed(transform, allowed: allowed, check: check)
            if followsCursor { plan.origin = plan.origin + anchor - nextAnchor }
            anchor = nextAnchor
        }
        if plan.needsContents { plan = try plan.transformed(allowed: allowed, check: check) }
        if preservingEntityPosition, plan.isEntityOnly { plan = try plan.movingEntity(to: original.position) }
        let stamp = StampPlacement(
            content: plan.content, anchor: anchor, predicate: plan.predicate, includeAir: plan.includeAir, label: plan.label)
        if validatingPosition {
            _ = try EditProposal.placement(plan).validatedEdits()
        } else {
            try stamp.validateFootprint(blocks: plan.blocks, creatures: plan.creatures, copies: plan.repeatCount)
        }
        return (plan, stamp, anchor)
    }
}

package enum PasteOptionsSource: Hashable, Sendable { case clipboard, placement }

package struct PasteOptionsTarget: Equatable, Sendable {
    package let source: PasteOptionsSource
    let clipboard: UInt64
    let stamp: UUID
    let preview: UUID?
}

struct PreparedClipboardPaste: Sendable {
    let content: PlacementContent
    let anchor: BlockPosition
    let transforms: [PasteOptionsInput.Transform]
    let spacing: Int
    let rotationAxis: BlockAxis
    let mirrorAxis: BlockAxis

    init(content: PlacementContent, anchor: BlockPosition, input: PasteOptionsInput) {
        self.content = content
        self.anchor = anchor
        transforms = input.transforms
        spacing = input.spacing
        rotationAxis = input.rotationAxis
        mirrorAxis = input.mirrorAxis
    }
}

extension EditingSession {
    package var pasteOptionsTarget: PasteOptionsTarget {
        pasteOptionsTarget(for: preview?.placement != nil || paintClipboard != nil ? .placement : .clipboard)
    }

    package func pasteOptionsTarget(for source: PasteOptionsSource) -> PasteOptionsTarget {
        PasteOptionsTarget(source: source, clipboard: clipboardTicket, stamp: placement.contentID, preview: preview?.placement?.contentID)
    }

    package func pasteOptionsClipboard(for source: PasteOptionsSource) -> BlockClipboard? {
        source == .clipboard ? clipboard : (preview?.placement?.content ?? placement.stamp?.content)?.sourceClipboard
    }

    package func pasteOptionsInput(for source: PasteOptionsSource? = nil, reset: Bool = false) -> PasteOptionsInput {
        let source = source ?? pasteOptionsTarget.source
        let value = pasteOptionsClipboard(for: source)
        if source == .clipboard {
            var options = reset ? PasteOptions() : pasteOptions
            options.blocks = options.blocks ?? (value?.isEntityOnly == false)
            options.creatures = options.creatures ?? true
            return PasteOptionsInput(
                options: options, spacing: reset ? 1 : preparedClipboardPaste?.spacing ?? min(512, max(1, max(value?.size.x ?? 1, value?.size.z ?? 1))),
                rotationAxis: reset ? .y : preparedClipboardPaste?.rotationAxis ?? .y,
                mirrorAxis: reset ? .x : preparedClipboardPaste?.mirrorAxis ?? .x,
                transforms: reset ? [] : preparedClipboardPaste?.transforms ?? [])
        }
        var options = reset ? PasteOptions() : placement.options
        if !reset, let plan = preview?.placement {
            options.copies = plan.repeatCount
            options.step = plan.step
            options.includeAir = plan.includeAir
        }
        options.blocks = reset ? value?.isEntityOnly == false : preview?.placement?.blocks ?? placement.blocks
        options.creatures = reset ? true : preview?.placement?.creatures ?? placement.creatures
        return PasteOptionsInput(
            options: options, spacing: reset ? 1 : placement.spacing, rotationAxis: reset ? .y : transformAxis, mirrorAxis: reset ? .x : mirrorAxis)
    }

    package func preparePasteOptions(
        _ input: PasteOptionsInput, target: PasteOptionsTarget,
        accept: @escaping @MainActor () -> Bool = { true }, accepted: @escaping @MainActor () -> Void = {}
    ) throws {
        guard !retired, !busy, !fileBusy, !brushModel.strokeActive, target == pasteOptionsTarget(for: target.source),
            preview == nil || preview?.placement != nil && preview?.placement?.source == nil,
            let value = pasteOptionsClipboard(for: target.source)
        else { throw WorldError.invalid("The placement changed; reopen Paste options") }
        guard input.blocks || input.creatures, (1...512).contains(input.spacing), input.transforms.count <= 256 else {
            throw WorldError.invalid("Keep blocks or entities enabled and choose spacing from 1 to 512 blocks")
        }
        let current = target.source == .placement ? preview?.placement : nil
        let hadPreview = current != nil
        let validatingPosition = hadPreview && !placement.awaitingTarget
        let originalAnchor = target.source == .clipboard ? clipboardAnchor : placementAnchor
        let content = target.source == .placement ? placement.stamp?.content ?? PlacementContent(value) : PlacementContent(value)
        let original = current ?? PlacementPlan(content: content, origin: (cornerA ?? virtualStructure?.origin ?? .zero) - originalAnchor)
        let followsCursor = hadPreview ? placement.followsCursor : true
        let revision = documentRevision
        let virtual = virtualStructure?.id
        let allowed = allowedStates
        let files = files
        _ = try input.options.applying(to: original, validatingPosition: false)
        prepareAction("Preparing paste options") { _, _ in
            try await files.runCancellable { check in
                try input.prepare(
                    original, anchor: originalAnchor, followsCursor: followsCursor, preservingEntityPosition: hadPreview,
                    validatingPosition: validatingPosition, allowed: allowed, check: check)
            }
        } receive: { [self] plan, stamp, anchor in
            guard !retired, accept(), pasteOptionsTarget(for: target.source) == target, documentRevision == revision, virtualStructure?.id == virtual else {
                throw CancellationError()
            }
            if target.source == .clipboard {
                pasteOptions = input.options
                preparedClipboardPaste = PreparedClipboardPaste(content: plan.content, anchor: anchor, input: input)
                statusModel.message = "Clipboard options accepted · Paste uses this copy"
                accepted()
                return
            }
            blockTransform.cancel()
            placement.freezeStamping(preservingPreview: true)
            placement.freezePlacement()
            _ = placement.setContents(blocks: input.blocks, creatures: input.creatures)
            transformAxis = input.rotationAxis
            mirrorAxis = input.mirrorAxis
            if hadPreview || input.options.copies > 1 {
                placement.stamp = stamp
                brushModel.pointerTool = .paint
                placement.anchor = anchor
                placement.awaitingTarget = !validatingPosition
                placement.followsCursor = followsCursor
                replacePreview(.placement(plan), accepting: previewDataInput)
            } else {
                installStamp(stamp, blocks: input.blocks, creatures: input.creatures)
            }
            placement.options = input.options
            placement.spacing = input.spacing
            placement.anchor = anchor
            statusModel.message = "Paste options accepted · Apply accepts the shown placement"
            accepted()
        }
    }
}
