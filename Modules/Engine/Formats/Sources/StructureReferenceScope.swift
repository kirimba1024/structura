import WorldModel

package enum StructureReferenceScope {
    package static let key = "StructuraReferenceDimension"

    package static func read(_ root: NBT) throws -> ObjectAnchors.Scope {
        guard let value = root[key] else { return .structure }
        guard let dimension = value.text, !dimension.isEmpty else { throw WorldError.invalid("Invalid structure reference dimension") }
        return .structureIn(dimension)
    }

    package static func applying(to root: NBT, scope: ObjectAnchors.Scope) -> NBT {
        guard let dimension = scope.dimension, case .compound(var fields) = root else { return root }
        fields[key] = .string(dimension)
        return .compound(fields)
    }
}
