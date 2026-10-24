import Voxel
import WorldModel
import Foundation

package struct NBTRow: Identifiable, Hashable, Sendable {
    package let path: [NBTPath.Component]
    package let label: String
    package let summary: String
    package let tag: UInt8
    package let childCount: Int?
    package var id: [NBTPath.Component] { path }
    package var depth: Int { path.count }
    package var editable: Bool { (1...6).contains(tag) || tag == 8 }
    package var pathText: String {
        path.map { component in
            switch component {
            case .key(let key): return "."+key
            case .index(let index): return "[\(index)]"
            }
        }.joined().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    package init(path: [NBTPath.Component], label: String, summary: String, tag: UInt8, childCount: Int?) {
        self.path = path
        self.label = label
        self.summary = summary
        self.tag = tag
        self.childCount = childCount
    }
}

package enum NBTOutline {
    package static let rowLimit = 5000

    package static func rows(_ root: NBT,expanded: Set<[NBTPath.Component]>) -> [NBTRow] {
        (try? rows(root,expanded: expanded,check: {})) ?? []
    }

    package static func rows(_ root: NBT,expanded: Set<[NBTPath.Component]>,paths: [[NBTPath.Component]]? = nil,allExpanded: Bool = false,check: () throws -> Void) throws -> [NBTRow] {
        var result: [NBTRow] = []
        func visit(_ node: NBT,path: [NBTPath.Component]) throws {
            try eachChild(node,check: check) { component,child in
                guard result.count < rowLimit else { return false }
                let childPath = path+[component]
                result.append(row(child,path: childPath))
                if allExpanded || expanded.contains(childPath) { try visit(child,path: childPath) }
                return result.count < rowLimit
            }
        }
        if let paths {
            for path in paths {
                try check()
                guard let node = NBTPath(components: path).value(in: root),result.count < rowLimit else { continue }
                result.append(row(node,path: path))
                if allExpanded || expanded.contains(path) { try visit(node,path: path) }
            }
        } else { try visit(root,path: []) }
        return result
    }

    package static func matches(_ root: NBT,text: String,limit: Int = 200) -> [NBTRow] {
        (try? matches(root,text: text,limit: limit,check: {})) ?? []
    }

    package static func matches(_ root: NBT,text: String,limit: Int = 200,paths: [[NBTPath.Component]]? = nil,check: () throws -> Void) throws -> [NBTRow] {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var result: [NBTRow] = []
        func visit(_ node: NBT,path: [NBTPath.Component]) throws {
            try eachChild(node,check: check) { component,child in
                guard result.count < limit else { return false }
                let childPath = path+[component],candidate = row(child,path: childPath)
                let haystack = (candidate.label+" "+(candidate.childCount == nil ? candidate.summary : "")).lowercased()
                if words.allSatisfy({ haystack.contains($0) }) { result.append(candidate) }
                try visit(child,path: childPath)
                return result.count < limit
            }
        }
        if let paths {
            for path in paths {
                try check()
                guard let node = NBTPath(components: path).value(in: root),result.count < limit else { continue }
                let candidate = row(node,path: path)
                let haystack = (candidate.label+" "+(candidate.childCount == nil ? candidate.summary : "")).lowercased()
                if words.allSatisfy({ haystack.contains($0) }) { result.append(candidate) }
                try visit(node,path: path)
            }
        } else { try visit(root,path: []) }
        return result
    }

    private static func eachChild(_ node: NBT,check: () throws -> Void,visit: (NBTPath.Component,NBT) throws -> Bool) throws {
        try check()
        switch node {
        case .compound(let fields):
            for key in fields.keys.sorted() {
                try check()
                if try !visit(.key(key),fields[key]!) { break }
            }
        case .list(_,let values):
            for index in values.indices {
                try check()
                if try !visit(.index(index),values[index]) { break }
            }
        default: break
        }
    }

    package static func children(_ node: NBT) -> [(NBTPath.Component,NBT)] {
        switch node {
        case .compound(let fields): return fields.keys.sorted().map { (.key($0),fields[$0]!) }
        case .list(_,let values): return values.enumerated().map { (.index($0.offset),$0.element) }
        default: return []
        }
    }

    package static func row(_ node: NBT,path: [NBTPath.Component]) -> NBTRow {
        let label: String
        switch path.last {
        case .key(let key)?: label = key
        case .index(let index)?: label = "[\(index)]"
        case nil: label = "root"
        }
        switch node {
        case .compound(let fields):
            let name = fields["id"]?.text.map { " "+$0 } ?? ""
            return NBTRow(path: path,label: label,summary: count(fields.count,"field")+name,tag: node.tag,childCount: fields.count)
        case .list(_,let values):
            return NBTRow(path: path,label: label,summary: count(values.count,"entry","entries"),tag: node.tag,childCount: values.count)
        default:
            return NBTRow(path: path,label: label,summary: display(node),tag: node.tag,childCount: nil)
        }
    }

    package static func display(_ node: NBT) -> String {
        switch node {
        case .byte(let n): return "\(n)b"
        case .short(let n): return "\(n)s"
        case .int(let n): return String(n)
        case .long(let n): return "\(n)L"
        case .float(let n): return "\(n)f"
        case .double(let n): return "\(n)d"
        case .string(let text): return text
        case .bytes(let values): return count(values.count,"byte")
        case .ints(let values): return count(values.count,"integer")
        case .longs(let values): return count(values.count,"long")
        case .list(_,let values): return count(values.count,"entry","entries")
        case .compound(let fields): return count(fields.count,"field")
        }
    }

    private static func count(_ value: Int,_ one: String,_ many: String? = nil) -> String {
        "\(value.formatted()) "+(value == 1 ? one : many ?? one+"s")
    }

    package static func typeName(_ tag: UInt8) -> String {
        ["end","byte","short","int","long","float","double","byte array","string","list","compound","int array","long array"][Int(min(tag,12))]
    }

    package static func editingText(_ node: NBT) -> String {
        if case .string(let text) = node { return text }
        let value = display(node)
        return node.tag >= 1 && node.tag <= 6 && node.tag != 3 ? String(value.dropLast()) : value
    }

    package static func value(_ text: String,like original: NBT) throws -> NBT {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        func number(_ suffixes: String) -> String {
            var value = trimmed.replacingOccurrences(of: "−",with: "-")
            if let last = value.last,suffixes.contains(last) { value.removeLast() }
            return value
        }
        func invalid() -> WorldError { WorldError.invalid("Enter a \(typeName(original.tag)) value") }
        switch original {
        case .byte:
            if trimmed == "true" { return .byte(1) }
            if trimmed == "false" { return .byte(0) }
            guard let n = Int8(number("bB")) else { throw invalid() }
            return .byte(n)
        case .short: guard let n = Int16(number("sS")) else { throw invalid() }; return .short(n)
        case .int: guard let n = Int32(number("")) else { throw invalid() }; return .int(n)
        case .long: guard let n = Int64(number("lL")) else { throw invalid() }; return .long(n)
        case .float: guard let n = Float(number("fF")),n.isFinite else { throw invalid() }; return .float(n)
        case .double: guard let n = Double(number("dD")),n.isFinite else { throw invalid() }; return .double(n)
        case .string: return .string(text)
        default: throw WorldError.invalid("Edit lists, compounds and arrays in the NBT text")
        }
    }

    package static func replacing(_ root: NBT,at path: [NBTPath.Component],text: String) throws -> NBT {
        let path = NBTPath(components: path)
        guard let original = path.value(in: root) else { throw WorldError.invalid("This field no longer exists") }
        return try path.replacing(in: root,with: value(text,like: original))
    }
}
