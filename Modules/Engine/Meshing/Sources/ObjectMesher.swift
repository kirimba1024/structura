import Assets
import Formats
import Foundation
import Minecraft
import RenderStyle
import Voxel
import WorldModel
import simd

package struct ObjectMesher {
    package struct TextGeometry {
        private var values: [Data: [ObjectQuad]] = [:]
        package private(set) var byteCount = 0
        package private(set) var hits = 0
        package let limit: Int

        package init(limit: Int = 4 << 20) { self.limit = max(0, limit) }

        mutating func quads(_ entity: WorldEntity, using items: EntityItems) throws -> [ObjectQuad]? {
            guard limit > 0, entity.id == "minecraft:text_display", case .compound(var fields) = entity.data else { return try items.quads(entity) }
            fields["Pos"] = nil
            fields["UUID"] = nil
            fields["UUIDMost"] = nil
            fields["UUIDLeast"] = nil
            var key = items.library.fingerprint
            key.append(try EntityTree.digest(.compound(fields)))
            if let value = values[key] {
                hits += 1
                return value
            }
            let value = try items.quads(entity)
            if let value {
                let cost = value.capacity * MemoryLayout<ObjectQuad>.stride + key.count + 128
                if cost <= limit - byteCount {
                    values[key] = value
                    byteCount += cost
                }
            }
            return value
        }
    }

    struct EntityContext: Equatable, Sendable {
        let light: UInt8?
        let bed: BlockState?
    }

    package let library: ObjectModels
    package var materials: MaterialLibrary? = nil

    static func savedLight(
        at offset: SIMD3<Float>, creature: Bool, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn]
    ) -> UInt8? {
        let point = SIMD3(Int(floor(offset.x)), Int(floor(offset.y + (creature ? 1 : 0))), Int(floor(offset.z)))
        if (0..<16).contains(point.x), (0..<16).contains(point.z) {
            return column.savedLight(x: point.x, y: point.y, z: point.z)
        }
        let address = column.address.offset(floorDiv(point.x, 16), floorDiv(point.z, 16))
        return neighbors[address]?.savedLight(x: point.x, y: point.y, z: point.z)
    }

    static func entityContext(
        _ entity: WorldEntity, at offset: SIMD3<Float>, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn]
    ) -> EntityContext {
        let bed = LivingRootPose.sleepingPosition(entity.data).flatMap { point -> BlockState? in
            guard let owner = point.column == column.address ? column : neighbors[point.column] else { return nil }
            return LivingRootPose.bed(at: point, in: owner)
        }
        return EntityContext(light: savedLight(at: offset, creature: true, column: column, neighbors: neighbors), bed: bed)
    }

    package func attach(
        to source: TerrainPacket, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn] = [:], cells: Set<BlockPosition>? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> TerrainPacket {
        var text = TextGeometry()
        return try attach(to: source, column: column, neighbors: neighbors, cells: cells, text: &text, check: check)
    }

    package func attach(
        to source: TerrainPacket, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn] = [:], cells: Set<BlockPosition>? = nil,
        text: inout TextGeometry, check: @Sendable () throws -> Void = {}
    ) throws -> TerrainPacket {
        try check()
        var packet = source
        packet.renderIdentity = nil
        var quads: [ObjectQuad] = []
        var approximate = source.approximateStates
        var creatures = false
        var entityLight: UInt8? = nil
        var entityBudgetReached = false
        var billboards: [EntityBillboard] = []
        var billboardIndices: [EntityBillboard: UInt32] = [:]
        var billboardBytes = 0
        func register(_ billboard: EntityBillboard) -> UInt32 {
            if let index = billboardIndices[billboard] { return index }
            guard billboard.valid, billboards.count < Int(RenderBillboardLimit) else { return 0 }
            billboards.append(billboard)
            billboardBytes += MemoryLayout<EntityBillboard>.stride
            let index = UInt32(billboards.count)
            billboardIndices[billboard] = index
            return index
        }
        let data = Dictionary(column.blockEntities.map { ($0.position, $0.data) }, uniquingKeysWith: { _, last in last })
        func append(_ part: [ObjectQuad], offset: SIMD3<Float>, lightOverride: UInt8? = nil) throws {
            try check()
            if creatures && entityBudgetReached { return }
            guard (quads.count + part.count) * MemoryLayout<ObjectQuad>.stride + billboardBytes <= 16 << 20 else {
                if creatures {
                    entityBudgetReached = true
                    return
                }
                throw WorldError.invalid("Object geometry exceeds the per-column budget")
            }
            let light: UInt8?
            if let lightOverride {
                light = lightOverride
            } else if creatures {
                light = entityLight
            } else {
                light = Self.savedLight(at: offset, creature: false, column: column, neighbors: neighbors)
            }
            if light == nil, !part.isEmpty, column.sourceBytes > 0 { packet.issues.insert(TerrainPacket.missingSavedLightIssue) }
            quads.append(
                contentsOf: part.map {
                    (creatures ? $0.translated(offset).creature() : $0.translated(offset).block(at: SIMD3(Int(offset.x), Int(offset.y), Int(offset.z)))).lit(
                        light)
                })
        }
        let selectedSections = cells.map { Set($0.filter { $0.column == column.address }.map(\.section)) }
        for sy in column.sections.keys.sorted() {
            if let selectedSections, !selectedSections.contains(sy) { continue }
            try check()
            let section = column.sections[sy]!
            let states = section.palette.map { state in
                if let display = LegacyBlockContext.displayState(state) {
                    approximate.insert(state.identifier)
                    return display
                }
                return state
            }
            let shapes = try states.enumerated().map { index, state in
                if index & 63 == 0 { try check() }
                return library.block(state) ?? (state.name == "minecraft:spawner" ? [] : nil)
            }
            if shapes.allSatisfy({ $0 == nil }) { continue }
            for (index, id) in section.indices.enumerated() {
                if index & 255 == 0 { try check() }
                guard let shape = shapes[Int(id)] else { continue }
                let x = index & 15
                let z = index >> 4 & 15
                let y = sy * 16 + (index >> 8)
                let position = BlockPosition(x: column.address.x * 16 + x, y: y, z: column.address.z * 16 + z)
                if let cells, !cells.contains(position) { continue }
                let state = states[Int(id)]
                var parts = BlockObjectDetails(library: library).apply(shape, state: state, data: data[position], approximate: &approximate)
                if state.name == "minecraft:spawner", let saved = data[position] {
                    let display = try SpawnerGeometry.build(saved, dataVersion: column.dataVersion, library: library, materials: materials, check: check)
                    parts += display.quads
                    approximate.formUnion(display.approximate)
                    packet.issues.formUnion(display.issues.map { "Spawner at \(position.x), \(position.y), \(position.z): " + $0 })
                }
                try append(BlockObjectDetails.orient(parts, state: state), offset: SIMD3(Float(x), Float(y), Float(z)))
            }
        }
        creatures = true
        var entityRanges: [EntityMeshRange] = []
        for entity in column.entities {
            try check()
            if entityBudgetReached { break }
            if let limitation = WolfPose.limitation(entity.data) { packet.issues.insert(limitation) }
            if let limitation = WitherPose.limitation(entity.data) { packet.issues.insert(limitation) }
            if let limitation = HumanoidPose.limitation(entity.data) { packet.issues.insert(limitation) }
            let start = quads.count
            let key = try EntityTree.renderKey(entity)
            defer {
                if entityBudgetReached {
                    quads.removeLast(quads.count - start)
                } else if start < quads.count {
                    entityRanges.append(EntityMeshRange(key: key, quads: start..<quads.count))
                }
            }
            let kind = entity.id.minecraftPath
            let effect = try EntityEffect.read(entity)
            let showsEffect = effect != nil && packet.effects.count < EntityEffect.columnLimit
            if let effect, showsEffect {
                packet.effects.append(effect)
                packet.minimumY = min(packet.minimumY, Int(floor(effect.position.y)))
                packet.maximumY = max(packet.maximumY, Int(ceil(effect.position.y)) + 33)
            }
            if effect != nil && !showsEffect {
                packet.issues.insert(
                    "Effect preview budget: showing the first \(EntityEffect.columnLimit) saved effects in chunk \(column.address.x), \(column.address.z). All records are kept; extra clouds and lightning use outlines."
                )
            }
            let position = SIMD3<Float>(
                Float(entity.position.x - Double(column.address.x * 16)), Float(entity.position.y), Float(entity.position.z - Double(column.address.z * 16)))
            guard abs(position.x) < 64, abs(position.z) < 64, abs(position.y) < 2048 else {
                approximate.insert("Entity outside its stored column: " + entity.id)
                continue
            }
            if ["marker", "interaction"].contains(kind) { continue }
            let context = Self.entityContext(entity, at: position, column: column, neighbors: neighbors)
            entityLight = context.light
            if ["minecraft:area_effect_cloud", "minecraft:lightning_bolt"].contains(entity.id) {
                if !showsEffect { try append(unavailableGeometry(entity), offset: position) }
                continue
            }
            do {
                if var details = try text.quads(entity, using: EntityItems(library: library, materials: materials)) {
                    if EntityDisplay.supports(entity) {
                        let display = try EntityDisplay(entity)
                        if display.billboard.mode != .fixed, !details.isEmpty {
                            let index = register(EntityBillboard(orientation: display.billboard).translated(position))
                            guard index > 0 else { throw WorldError.invalid("Display billboard exceeds the per-column transform budget") }
                            details = details.map { $0.billboard(index) }
                        }
                    } else if let billboard = EntityItems.spriteBillboard(entity) {
                        let index = register(billboard.translated(position))
                        guard index > 0 else { throw WorldError.invalid("Sprite billboard exceeds the per-column transform budget") }
                        details = details.map { $0.billboard(index) }
                    }
                    try append(details, offset: position, lightOverride: EntityDisplay.supports(entity) ? try EntityDisplay.light(entity) : nil)
                    continue
                }
            } catch is CancellationError { throw CancellationError() } catch {
                guard EntityDisplay.supports(entity) else { throw error }
                packet.issues.insert("Display entity \(entity.id): \(error.localizedDescription)")
                approximate.insert(MeshApproximation.entity(entity.id))
                try append(unavailableGeometry(entity), offset: position)
                continue
            }
            guard let appearance = EntityAppearance(entity, models: library) else {
                let resource =
                    (entity.data["Item"] ?? entity.data["item"])?["id"]?.text ?? (entity.data["BlockState"] ?? entity.data["block_state"])?["Name"]?.text
                    ?? entity.id
                let description = resource == entity.id ? entity.id : "\(resource) (\(entity.id))"
                if showsEffect {
                    packet.issues.insert("Entity model unavailable: \(description). Showing its effect preview.")
                    continue
                }
                approximate.insert(MeshApproximation.entity(entity.id))
                packet.issues.insert("Entity model unavailable: \(description). Showing an outline of its bounds.")
                try append(unavailableGeometry(entity), offset: position)
                continue
            }
            if appearance.approximateBaby { approximate.insert("Baby proportions: " + entity.id) }
            let boat = kind == "boat" || kind == "chest_boat"
            let cart = kind.hasSuffix("minecart")
            let coordinates = appearance.placement(yaw: boat || cart ? appearance.bodyYaw + 90 : appearance.bodyYaw)
            let placement = appearance.modelTransform(entity, bed: context.bed)
            func point(_ vertex: SIMD3<Float>) -> SIMD3<Float> {
                if let placement {
                    let p = placement * SIMD4(vertex, 1)
                    return coordinates.point(SIMD3(p.x, p.y, p.z))
                }
                return coordinates.point(vertex)
            }
            let clothing = VillagerClothing(entity, models: library)
            let nativeCreature = library.creatures[kind] != nil
            func mesh(
                _ layer: String, _ texture: String, tint: UInt32 = 0xffff_ffff, only: Set<String>? = nil, hidesHead: Bool = false, surfaceLayer: UInt8 = 0,
                surface: SurfaceMaterial? = nil, hiddenParts: Set<String> = []
            ) -> [ObjectQuad] {
                let young = appearance.exactBaby ? library.models[layer + "_BABY"] : nil
                guard let model = young ?? library.models[layer], library.atlas.tiles[texture] != nil else { return [] }
                let hierarchy = library.parts[layer + (young == nil ? "" : "_BABY")]
                if kind == "end_crystal", let hierarchy, let geometry = EndCrystalModel.geometry(hierarchy, data: entity.data) {
                    return geometry.map { vertices in
                        ObjectQuad(
                            points: vertices.map { SIMD3($0[0], $0[1], $0[2]) },
                            uv: vertices.map { library.atlas.uv(SIMD2($0[3], $0[4]), texture: texture, normalized: true) }, tint: tint, lowAlphaCutoff: true
                        )
                    }
                }
                let needsPose =
                    only != nil || clothing != nil || !hiddenParts.isEmpty || appearance.riding || EntityModelParts.requiresPose(entity.data)
                let surface = surface.map { nativeCreature ? SurfaceMaterial(flags: $0.flags & ~RenderSurfaceSingleSided | RenderSurfaceTwoSided) : $0 }
                func quad(_ vertices: [[Float]]) -> ObjectQuad {
                    let points = vertices.map { point(SIMD3($0[0], $0[1], $0[2])) }
                    return ObjectQuad(
                        points: points, uv: vertices.map { library.atlas.uv(SIMD2($0[3], $0[4]), texture: texture, normalized: true) }, tint: tint,
                        singleSided: !nativeCreature, surface: surface
                    ).layered(surfaceLayer)
                }
                if kind == "ender_dragon", let hierarchy,
                    let geometry = DragonModel.geometry(hierarchy, phase: entity.data["DragonPhase"]?.integer)
                {
                    return geometry.map(quad)
                }
                if needsPose, let hierarchy {
                    return ArticulatedModel.faces(
                        hierarchy, data: entity.data, only: only, hiddenParts: hiddenParts.union(hidesHead ? ["head", "hat"] : []), riding: appearance.riding,
                        headYaw: appearance.headYaw
                    ).map(quad)
                }
                return model.map(quad)
            }
            let equipment = EntityEquipment(entity.data)
            let visible = (entity.data["Invisible"]?.integer ?? entity.data["invisible"]?.integer ?? 0) == 0
            if visible {
                let body: Set<String>? =
                    kind == "breeze"
                    ? ["head", "rods"]
                    : kind == "player"
                        ? [
                            "head", "hat", "body", "jacket", "left_arm", "right_arm", "left_sleeve", "right_sleeve", "left_leg", "right_leg", "left_pants",
                            "right_pants",
                        ] : nil
                let surface: SurfaceMaterial? =
                    kind == "breeze" ? .init(alpha: .blend, cutoff: 0.1) : ["frog", "slime"].contains(kind) ? .init(alpha: .cutout, cutoff: 0.1) : nil
                try append(
                    mesh(appearance.layer, appearance.texture, only: body, surface: surface, hiddenParts: kind == "breeze" ? ["eyes"] : []), offset: position)
                if kind == "slime" {
                    try append(mesh("SLIME_OUTER", appearance.texture, surfaceLayer: 1, surface: .init(alpha: .blend, cutoff: 0.1)), offset: position)
                }
                if let clothing {
                    packet.issues.formUnion(clothing.issues)
                    for (index, layer) in clothing.layers.enumerated() {
                        try append(mesh(appearance.layer, layer.texture, hidesHead: layer.hidesHead, surfaceLayer: UInt8(index + 1)), offset: position)
                    }
                }
            }
            if kind == "breeze" {
                try append(
                    mesh(
                        "BREEZE_WIND", "entity/breeze/breeze_wind", only: ["wind_body"], surfaceLayer: 1,
                        surface: .init(alpha: .blend, cutoff: 0.1, shaded: false, fadesToBlack: true)), offset: position)
                try append(
                    mesh(
                        "BREEZE", "entity/breeze/breeze_eyes", only: ["head"], surfaceLayer: 2,
                        surface: .init(alpha: .blend, cutoff: 0.1, emissive: true, fadesToBlack: true)), offset: position)
            }
            if entity.id == "minecraft:enderman", let saved = entity.data["carriedBlockState"] {
                let catalog = try (materials?.blockCatalog ?? BlockCatalog.shared).get()
                let state = EndermanPose.block(saved, catalog: catalog)
                if state?.isAir != true {
                    let block = state.flatMap { EntityItems(library: library, materials: materials).block($0) }
                    if block == nil {
                        let name = saved["Name"]?.text ?? "carriedBlockState"
                        approximate.insert("Carried block: " + name)
                        packet.issues.insert("Carried block preview unavailable: " + name + " on " + entity.id + ". Showing an outline; saved data is kept.")
                    }
                    let parts = block ?? unavailableGeometry(lower: SIMD3(-0.5, 0, -0.5), upper: SIMD3(0.5, 1, 0.5))
                    try append(
                        parts.map { quad in
                            quad.reshaped(
                                quad.points.map { vertex in
                                    let p = EndermanPose.blockTransform * SIMD4(vertex.x + 0.5, vertex.y, vertex.z + 0.5, 1)
                                    return point(SIMD3(p.x, p.y, p.z) * 16)
                                }
                            )
                        }, offset: position)
                }
            }
            if visible, kind == "sheep", (entity.data["Sheared"]?.number ?? 0) == 0 {
                let color = max(0, min(15, entity.data["Color"]?.integer ?? 0))
                try append(mesh("SHEEP_FUR", "entity/sheep/sheep_fur", tint: BlockObjectDetails.dyes[color]), offset: position)
            }
            let armorParts: [Set<String>] = [
                ["left_leg", "right_leg"], ["body", "left_leg", "right_leg"], ["body", "left_arm", "right_arm"], ["head", "hat"],
            ]
            for (slot, item) in equipment.armor.prefix(4).enumerated() {
                guard let id = item["id"]?.text, id != "minecraft:air" else { continue }
                guard ResourceIdentifier(id).namespace == "minecraft", id.hasSuffix(["_boots", "_leggings", "_chestplate", "_helmet"][slot]) else {
                    approximate.insert("Equipment: " + id)
                    packet.issues.insert("Equipment preview unavailable: " + id + " on " + entity.id + ". Saved equipment is kept.")
                    continue
                }
                let material = id.minecraftPath.split(separator: "_").first.map(String.init) ?? ""
                let texture = "models/armor/" + (material == "golden" ? "gold" : material) + "_layer_" + (slot == 1 ? "2" : "1")
                let layer = appearance.layer + (slot == 1 ? "_INNER_ARMOR" : "_OUTER_ARMOR")
                guard library.parts[layer] != nil, library.atlas.tiles[texture] != nil else {
                    approximate.insert("Equipment: " + id)
                    packet.issues.insert("Equipment preview unavailable: " + id + " on " + entity.id + ". Saved equipment is kept.")
                    continue
                }
                let color = item["components"]?["minecraft:dyed_color"]?["rgb"]?.integer ?? item["tag"]?["display"]?["color"]?.integer
                let tint = material == "leather" ? MaterialLibrary.linearTint(Self.rgb(color ?? 10_511_680)) : 0xffff_ffff
                try append(mesh(layer, texture, tint: tint, only: armorParts[slot], surfaceLayer: 4), offset: position)
                if material == "leather" { try append(mesh(layer, texture + "_overlay", only: armorParts[slot], surfaceLayer: 5), offset: position) }
                if let trim = item["components"]?["minecraft:trim"] ?? item["tag"]?["Trim"] {
                    guard let patternName = trim["pattern"]?.text ?? trim["pattern"]?["asset_id"]?.text,
                        let materialName = trim["material"]?.text ?? trim["material"]?["asset_name"]?.text
                    else {
                        approximate.insert("Armor trim: " + id)
                        continue
                    }
                    let pattern = ResourceIdentifier(patternName)
                    let trimMaterial = ResourceIdentifier(materialName)
                    guard pattern.namespace == "minecraft", trimMaterial.namespace == "minecraft", !pattern.path.isEmpty, !trimMaterial.path.isEmpty else {
                        approximate.insert("Armor trim: " + id + " (" + patternName + ", " + materialName + ")")
                        continue
                    }
                    let base = "trims/models/armor/" + pattern.path + (slot == 1 ? "_leggings" : "") + "_" + trimMaterial.path
                    let darker = trimMaterial.path == (material == "golden" ? "gold" : material) && library.atlas.tiles[base + "_darker"] != nil
                    let trimTexture = base + (darker ? "_darker" : "")
                    if library.atlas.tiles[trimTexture] != nil {
                        try append(mesh(layer, trimTexture, only: armorParts[slot], surfaceLayer: 6), offset: position)
                    } else {
                        approximate.insert("Armor trim: " + id)
                    }
                }
            }
            if kind == "pig" || kind == "strider", entity.data["Saddle"]?.integer == 1 {
                try append(mesh(kind.uppercased() + "_SADDLE", "entity/" + kind + "/" + kind + "_saddle", surfaceLayer: 1), offset: position)
            }
            if kind == "cat" || kind == "wolf", entity.data["Owner"] != nil {
                let color = max(0, min(15, entity.data["CollarColor"]?.integer ?? 14))
                try append(
                    mesh(
                        kind == "cat" ? "CAT_COLLAR" : appearance.layer, "entity/" + kind + "/" + kind + "_collar", tint: BlockObjectDetails.dyes[color],
                        surfaceLayer: 1), offset: position)
            }
            if kind != "armor_stand" || entity.data["ShowArms"]?.integer == 1 {
                for (slot, item) in equipment.hands.prefix(2).enumerated() where HumanoidPose.hasItem(item) {
                    let left = slot == 0 ? entity.data["LeftHanded"]?.integer == 1 : entity.data["LeftHanded"]?.integer != 1
                    let mouth = kind == "fox" && slot == 0
                    let arm = mouth ? "head" : left ? "left_arm" : "right_arm"
                    guard let root = library.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")],
                        let anchor = ArticulatedModel.anchor(root, name: arm, data: entity.data, riding: appearance.riding, headYaw: appearance.headYaw),
                        let parts = EntityItems(library: library, materials: materials).stack(item)
                    else {
                        let id = item["id"]?.text ?? entity.id
                        approximate.insert("Held item: " + id)
                        packet.issues.insert("Held item preview unavailable: " + id + " on " + entity.id + ". Saved equipment is kept.")
                        continue
                    }
                    let held = parts.map { quad in
                        quad.reshaped(
                            quad.points.map { vertex in
                                let local =
                                    mouth
                                    ? SIMD4(1 + vertex.x * 8, 4.5 - vertex.z * 8, -8 + (vertex.y - 0.5) * 8, 1)
                                    : SIMD4(vertex.x * 8, 10 - vertex.y * 8, vertex.z * 8, 1)
                                let p = anchor * local
                                return point(SIMD3(p.x, p.y, p.z))
                            }
                        )
                    }
                    try append(held, offset: position)
                }
            }
        }
        if entityBudgetReached {
            packet.issues.insert(
                "Entity geometry budget: showing \(entityRanges.count) of \(column.entities.count) saved entities in chunk \(column.address.x), \(column.address.z). All records remain available for inspection and editing."
            )
        }
        packet.objects = quads
        packet.entityRanges = entityRanges
        packet.approximateStates = approximate
        packet.billboards = billboards
        for quad in quads {
            let bounds = EntityDisplay.bounds(quad, billboards: billboards)
            packet.minimumY = min(packet.minimumY, Int(floor(bounds.lower.y)))
            packet.maximumY = max(packet.maximumY, Int(ceil(bounds.upper.y)) + 1)
        }
        return packet
    }

    private static func rgb(_ value: Int) -> UInt32 {
        let n = UInt32(truncatingIfNeeded: value)
        return ((n >> 16) & 255) | (n & 0xff00) | ((n & 255) << 16) | 0xff00_0000
    }

    private func unavailableGeometry(_ entity: WorldEntity) -> [ObjectQuad] {
        guard let bounds = EntityBounds.box(entity) else { return [] }
        let lower = SIMD3<Float>(bounds.lower - entity.position)
        let upper = SIMD3<Float>(bounds.upper - entity.position)
        return unavailableGeometry(lower: lower, upper: upper)
    }

    private func unavailableGeometry(lower: SIMD3<Float>, upper: SIMD3<Float>) -> [ObjectQuad] {
        let width = min(0.025, (upper - lower).min() / 8)
        let uv = library.atlas.uv(SIMD2(repeating: 0.5), texture: ObjectAtlas.placeholderTexture, normalized: true)
        return (0..<6).flatMap { side in
            let corners = ModelGeometry.points(side, lo: lower, hi: upper)
            let a = corners[0]
            let u = corners[1] - a
            let v = corners[3] - a
            let du = width / simd_length(u)
            let dv = width / simd_length(v)
            let strips: [(Float, Float, Float, Float)] = [(0, 0, 1, dv), (0, 1 - dv, 1, 1), (0, dv, du, 1 - dv), (1 - du, dv, 1, 1 - dv)]
            return strips.map { x0, y0, x1, y1 in
                ObjectQuad(
                    points: [a + u * x0 + v * y0, a + u * x1 + v * y0, a + u * x1 + v * y1, a + u * x0 + v * y1],
                    uv: Array(repeating: uv, count: 4), tint: MaterialLibrary.linearTint(0xff40_bfff))
            }
        }
    }
    package init(library: ObjectModels, materials: MaterialLibrary? = nil) {
        self.library = library
        self.materials = materials
    }
}
