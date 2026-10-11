import Document
import Voxel
import Meshing
import Formats
import WorldModel
import Foundation

struct IndividualCountInput: Sendable {
    private(set) var text: String
    private(set) var revision: UInt64 = 0
    private var loaded: Int
    var value: Int { Int(text) ?? loaded }
    var hasChanges: Bool { text != String(loaded) }

    init(_ value: Int = 1) { text = String(value); loaded = value }
    mutating func edit(_ value: Int) { edit(String(value)) }
    mutating func edit(_ text: String) { self.text = text; revision &+= 1 }

    @discardableResult mutating func receive(_ value: Int,revision: UInt64,editing: Bool) -> Bool {
        guard self.revision == revision,!editing,!hasChanges else { return false }
        text = String(value); loaded = value
        return true
    }

    mutating func accept(_ template: IndividualTemplate) throws {
        guard template.kind == .item,let amount = try Self.amount(in: template) else { return }
        accept(amount)
    }

    mutating func accept(_ amount: Int) { text = String(amount); loaded = amount; revision &+= 1 }

    func preparing(_ template: IndividualTemplate) throws -> IndividualTemplate {
        guard template.kind == .item,hasChanges else { return template }
        guard let amount = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),(1...127).contains(amount) else {
            throw WorldError.invalid("Item count must be a whole number from 1 to 127. Your input is kept.")
        }
        let current = try Self.amount(in: template)
        guard current == loaded || current == amount else {
            throw WorldError.invalid("Item count also changed in NBT. Match the count field to the NBT value before placing.")
        }
        return try template.settingCount(amount)
    }

    private static func amount(in template: IndividualTemplate) throws -> Int? {
        let root = try SNBT.decode(template.text),stack = root["Item"] ?? root["item"]
        return ItemStackSchema.countTag(in: stack)?.integer
    }
}
