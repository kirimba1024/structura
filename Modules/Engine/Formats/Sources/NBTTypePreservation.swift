import WorldModel

package enum NBTTypePreservation {
    package static func restore(_ input: NBT,from original: NBT) -> NBT {
        var current: (NBT,NBT?,Bool)? = (input,original,false),value: NBT?,stack: [NBTTypeFrame] = []
        while true {
            if let (node,original,inventory) = current {
                if case .list(_,let items) = node,items.isEmpty,case .list(let tag,_)? = original {
                    value = .list(type: tag,[])
                } else if let original,let frame = NBTTypeFrame(node,original: original,inventory: inventory) {
                    if let next = frame.next() { stack.append(frame); current = next; continue }
                    value = frame.result()
                } else { value = node }
                current = nil
            }
            guard let result = value else { return input }
            guard let frame = stack.last else { return result }
            frame.accept(result)
            if let next = frame.next() { current = next; value = nil }
            else { stack.removeLast(); value = frame.result() }
        }
    }
}

private final class NBTTypeFrame {
    private var cursor: NBTChildCursor
    private let compound: Bool
    private let previousFields: [String:NBT]
    private let previousItems: [NBT]
    private let slots: [Int:NBT]?
    private let tag: UInt8
    private var name: String?
    private var fields: [String:NBT] = [:]
    private var items: [NBT] = []

    init?(_ value: NBT,original: NBT,inventory: Bool) {
        cursor = NBTChildCursor(value,depth: 0)
        switch (value,original) {
        case (.compound,.compound(let old)):
            compound = true; previousFields = old; previousItems = []; slots = nil; tag = 0
        case (.list(let type,let values),.list(let oldType,let old)):
            compound = false; previousFields = [:]; previousItems = old; tag = values.first?.tag ?? oldType
            let keys = inventory && type == 10 && oldType == 10 ? values.compactMap { $0["Slot"]?.integer } : []
            let oldKeys = keys.count == values.count ? old.compactMap { $0["Slot"]?.integer } : []
            if inventory,type == 10,oldType == 10,keys.count == values.count,oldKeys.count == old.count,
               Set(keys).count == keys.count,Set(oldKeys).count == oldKeys.count {
                slots = Dictionary(uniqueKeysWithValues: zip(oldKeys,old))
            } else { slots = nil }
            items.reserveCapacity(values.count)
        default: return nil
        }
    }

    func next() -> (NBT,NBT?,Bool)? {
        let index = cursor.index
        guard let (name,value) = cursor.next() else { return nil }
        self.name = name
        if let name { return (value,previousFields[name],["Items","Inventory","EnderItems"].contains(name)) }
        if let slots { return (value,value["Slot"]?.integer.flatMap { slots[$0] },false) }
        return (value,index < previousItems.count ? previousItems[index] : nil,false)
    }

    func accept(_ value: NBT) {
        if let name { fields[name] = value } else { items.append(value) }
    }

    func result() -> NBT { compound ? .compound(fields) : .list(type: tag,items) }
}
