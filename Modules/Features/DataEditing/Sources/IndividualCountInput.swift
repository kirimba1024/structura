import Document
import Formats
import Foundation
import WorldModel

package struct IndividualCountInput: Sendable {
    package private(set) var text: String
    package private(set) var revision: UInt64 = 0
    private var loaded: Int
    package var value: Int { Int(text) ?? loaded }
    package var hasChanges: Bool { text != String(loaded) }

    package init(_ value: Int = 1) {
        text = String(value)
        loaded = value
    }
    package mutating func edit(_ value: Int) { edit(String(value)) }
    package mutating func edit(_ text: String) {
        self.text = text
        revision &+= 1
    }

    @discardableResult package mutating func receive(_ value: Int, revision: UInt64, editing: Bool) -> Bool {
        guard self.revision == revision, !editing, !hasChanges else { return false }
        text = String(value)
        loaded = value
        return true
    }

    package mutating func accept(_ template: IndividualTemplate) throws {
        guard template.kind == .item, let amount = try Self.amount(in: template) else { return }
        accept(amount)
    }

    package mutating func accept(_ amount: Int) {
        text = String(amount)
        loaded = amount
        revision &+= 1
    }

    package func problem(dataVersion: Int) -> String? {
        let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
        guard let amount = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), (1...maximum).contains(amount) else {
            return "Item count must be a whole number from 1 to \(maximum). Your input is kept."
        }
        return nil
    }

    package func preparing(_ template: IndividualTemplate) throws -> IndividualTemplate {
        guard template.kind == .item, hasChanges else { return template }
        if let problem = problem(dataVersion: template.dataVersion) { throw WorldError.invalid(problem) }
        let amount = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))!
        let current = try Self.amount(in: template)
        guard current == loaded || current == amount else {
            throw WorldError.invalid("Item count also changed in NBT. Match the count field to the NBT value before placing.")
        }
        return try template.settingCount(amount)
    }

    private static func amount(in template: IndividualTemplate) throws -> Int? {
        let root = try SNBT.decode(template.text)
        let stack = root["Item"] ?? root["item"]
        return ItemStackSchema.countTag(in: stack)?.integer
    }
}
