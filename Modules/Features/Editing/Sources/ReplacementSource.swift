import Formats
import Voxel
import WorldModel

extension EditingSession {
    package var replacementSourceExpression: String {
        let filter = materialModel.replacement.filterExpression
        guard !materialModel.replaceAll else { return filter }
        guard let parsed = try? BlockState(identifier: materialModel.replaceIdentifier) else {
            return filter.isEmpty ? materialModel.replaceIdentifier : "(" + materialModel.replaceIdentifier + ") & (" + filter + ")"
        }
        let exact = materialModel.replaceMatch == .exactState
        let state = exact ? (try? BlockCatalog.resolve(materialModel.replaceIdentifier)) ?? parsed : parsed
        let source = exact ? state.identifier : state.name
        if var conditions = BlockConditionSet(expression: filter), conditions.included.isEmpty {
            conditions.included = [state.name]
            if exact {
                for (key, value) in state.properties {
                    if let current = conditions.properties[key], current != value { return "(" + source + ") & (" + filter + ")" }
                    conditions.properties[key] = value
                }
            }
            return conditions.expression
        }
        return filter.isEmpty ? source : "(" + source + ") & (" + filter + ")"
    }

    package var replacementSourceMatch: ReplaceMatchMode {
        materialModel.replaceAll && materialModel.replaceMatch == .exactState ? .allStates : materialModel.replaceMatch
    }

    package var replacementHasSingleSource: Bool { !materialModel.replaceAll }
    package var replacementSourceCanEdit: Bool { BlockConditionSet(expression: replacementSourceExpression) != nil }

    package func setReplacementSourceExpression(_ expression: String) {
        guard var conditions = BlockConditionSet(expression: expression) else {
            materialModel.replaceAll = true
            materialModel.replacement.filterExpression = expression
            return
        }
        if conditions.included.count == 1, var state = try? BlockState(identifier: conditions.included[0]) {
            if !materialModel.replaceAll, materialModel.replaceMatch == .exactState,
                let previous = try? BlockCatalog.resolve(materialModel.replaceIdentifier), previous.name == state.name,
                !Set(previous.properties.keys).isSubset(of: Set(conditions.properties.keys).union(state.properties.keys))
            {
                materialModel.replaceMatch = .allStates
            }
            if materialModel.replaceAll, materialModel.replacement.filterExpression.isEmpty, materialModel.replaceMatch != .material {
                materialModel.replaceMatch = .exactState
            }
            if materialModel.replaceMatch == .exactState {
                var properties = state.properties
                properties.merge(conditions.properties) { _, current in current }
                state = BlockState(name: state.name, properties: properties)
                conditions.properties = [:]
            }
            materialModel.replaceIdentifier = state.identifier
            materialModel.replaceAll = false
            conditions.included = []
        } else {
            materialModel.replaceAll = true
        }
        materialModel.replacement.filterExpression = conditions.expression
    }

    package func setReplacementSourceMatch(_ match: ReplaceMatchMode) {
        let expression = replacementSourceExpression
        guard BlockConditionSet(expression: expression) != nil else {
            statusModel.showActionError("Clear the preserved source conditions before changing their matching mode")
            return
        }
        materialModel.replaceMatch = match
        if match == .exactState {
            materialModel.replaceAll = true
            setReplacementSourceExpression(expression)
        }
    }
}
