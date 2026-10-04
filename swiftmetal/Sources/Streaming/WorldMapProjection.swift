import Foundation
import QuartzCore

extension WorldMap {
    func projected(_ geometry: MapGeometry, view: DocumentView, ticket: UInt64, includeMarkers: Bool) async {
        let records = await store.recordsCartography
        let visitedOnly = localPresentation || records
        let storeRevision = visitedOnly && geometry.mode != .surface
            ? await store.cartographySignature(geometry.columns) : await store.cachedRevision
        if cachedRevision != storeRevision { projectedFrames.removeAll(); cachedRevision = storeRevision }
        if geometry.mode == .surface,let overview {
            let revision = await overview.historyRevision
            if historyRevision != revision { projectedFrames.removeAll(); historyRevision = revision }
        }
        let dependencies = view.dependencies(in: geometry.bounds)
        let span = max(geometry.bounds.dimensions[geometry.projection.horizontalAxis],geometry.bounds.dimensions[geometry.projection.verticalAxis])
        let needsMarkers = includeMarkers && (localPresentation || span <= 528)
        if let index = projectedFrames.firstIndex(where: { $0.geometry == geometry && $0.dependencies == dependencies && (!needsMarkers || $0.frame.hasEntityMarkers) }) {
            let cached = projectedFrames.remove(at: index)
            projectedFrames.append(cached)
            var frame = cached.frame
            frame.revision = ticket
            frame.documentRevision = view.revision
            await publish(frame)
            return
        }
        if (visitedOnly || geometry.step > 1 && span > 528),geometry.mode == .surface,geometry.projection == .top,let overview {
            let resolutions = [geometry.width]
            for resolution in resolutions {
                var request = geometry
                request.step = max(geometry.step, (span + resolution - 1) / resolution)
                guard var frame = await overview.project(request, view: view, revision: ticket), !Task.isCancelled,
                    ticket == self.ticket
                else { return }
                frame.documentRevision = view.revision
                frame.dependencies = dependencies
                frame.isComplete = frame.isComplete && resolution == resolutions.last
                if needsMarkers,frame.isComplete {
                    let entities = await store.cartographyEntities(geometry.columns,view: view)
                    let (markers,images) = await markers(entities,geometry: geometry)
                    guard !Task.isCancelled,ticket == self.ticket else { return }
                    frame.entities = markers; frame.icons = images; frame.hasEntityMarkers = true
                }
                if frame.isComplete { remember(frame,geometry: geometry,dependencies: dependencies) }
                await publish(frame)
            }
            return
        }
        let points = geometry.columns
        var columns = (try? await store.cartographyColumns(points))?.mapValues { view.column($0) } ?? [:]
        let center = geometry.bounds.lower.vector + (geometry.bounds.upper.vector - geometry.bounds.lower.vector)/2
        let missing = (visitedOnly ? [] : points.filter { columns[$0] == nil }).sorted {
            let a = abs(Double($0.x*16+8)-center.x)+abs(Double($0.z*16+8)-center.z)
            let b = abs(Double($1.x*16+8)-center.x)+abs(Double($1.z*16+8)-center.z)
            return a == b ? $0 < $1 : a < b
        }
        var loaded = columns.count
        var lastPublish = CACurrentMediaTime()
        if !columns.isEmpty,!missing.isEmpty {
            await publishProjection(geometry,columns: columns,view: view,ticket: ticket,loaded: loaded,total: points.count,complete: false,includeMarkers: includeMarkers)
        }
        let store = store
        await withTaskGroup(of: (ColumnAddress, ChunkColumn?).self) { group in
            var next = 0
            func schedule(_ address: ColumnAddress) {
                group.addTask { (address, (try? await store.read(address)) ?? view.created[address]) }
            }
            while next < min(4, missing.count) {
                schedule(missing[next])
                next += 1
            }
            for await (address, column) in group {
                guard !Task.isCancelled, ticket == self.ticket else {
                    group.cancelAll()
                    return
                }
                if let column { columns[address] = view.column(column) }
                loaded += 1
                if next < missing.count {
                    schedule(missing[next])
                    next += 1
                }
                let now = CACurrentMediaTime()
                if loaded < points.count,(now-lastPublish >= 0.05 || loaded == 1),!columns.isEmpty {
                    await publishProjection(geometry,columns: columns,view: view,ticket: ticket,loaded: loaded,total: points.count,complete: false,includeMarkers: includeMarkers)
                    lastPublish = CACurrentMediaTime()
                }
            }
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        await publishProjection(geometry,columns: columns,view: view,ticket: ticket,loaded: loaded,total: points.count,complete: true,includeMarkers: includeMarkers)
    }

    private func publishProjection(_ geometry: MapGeometry,columns: [ColumnAddress: ChunkColumn],view: DocumentView,
                                   ticket: UInt64,loaded: Int,total: Int,complete: Bool,includeMarkers: Bool) async {
        guard !Task.isCancelled,ticket == self.ticket else { return }
        let captured = columns
        let materials = materials
        let surfaces = surfaces
        guard
            let result = try? await compute.runCancellable({ check in
                if geometry.projection.depthAxis == 1 {
                    return try surfaces.build(geometry, columns: captured, view: view, materials: materials, check: check)
                }
                return try MapProjectionRaster.build(geometry, columns: captured, materials: materials, check: check)
            }),
            !Task.isCancelled, ticket == self.ticket
        else { return }
        let profile = geometry.projection.verticalAxis == 1
            ? try? await compute.run { MapHeightProfile(result,geometry: geometry) } : nil
        let extent = max(geometry.width,geometry.height)
        let scale = !localPresentation && complete && geometry.step == 1 ? [8,4,2,1].first { extent*$0 <= 1536 } ?? 1 : 1
        let pixels =
            scale == 1
            ? result.pixels
            : (try? await compute.runCancellable { check in
                try MapTextureRaster.build(
                    result, geometry: geometry, columns: captured, materials: materials, scale: scale, check: check)
            }) ?? result.pixels
        guard !Task.isCancelled, ticket == self.ticket else { return }
        var frame = MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: pixels, loaded: loaded,
            total: total, revision: ticket, geometry: geometry,
            depths: result.depths, isComplete: complete, isApproximate: geometry.step > 1,
            occupiedHeight: result.occupiedHeight(in: geometry),
            heightProfile: profile,
            pixelScale: pixels.count == result.pixels.count ? 1 : scale,
            known: result.known, coverage: MapCoverage.rectangles(result.known, width: geometry.width, height: geometry.height), documentRevision: view.revision,dependencies: view.dependencies(in: geometry.bounds))
        if localPresentation,complete {
            let cache = tileCache
            frame.textures = try? await compute.runCancellable { check in
                try MapTextureGrid.build(result,geometry: geometry,columns: captured,materials: materials,cache: cache,check: check)
            }
        }
        frame.hasEntityMarkers = complete && includeMarkers && columns.values.allSatisfy { $0.entities.isEmpty }
        if complete,includeMarkers {
            let entities = columns.keys.sorted().flatMap { columns[$0]!.entities }
            let (markers,images) = await markers(entities,geometry: geometry)
            frame.hasEntityMarkers = true
            frame.entities = markers
            frame.icons = images
        }
        guard !Task.isCancelled,ticket == self.ticket else { return }
        if complete { remember(frame,geometry: geometry,dependencies: view.dependencies(in: geometry.bounds)) }
        await publish(frame)
    }

    private func remember(_ frame: MapFrame, geometry: MapGeometry, dependencies: DocumentDependencies) {
        projectedFrames.removeAll { $0.geometry == geometry && $0.dependencies == dependencies }
        projectedFrames.append((geometry, dependencies, frame))
        while projectedFrames.count > 12
            || projectedFrames.reduce(0, { $0 + $1.frame.pixels.count + ($1.frame.depths?.count ?? 0) * 4 + ($1.frame.known?.count ?? 0) + $1.frame.coverage.count*32 + ($1.frame.textures?.byteCount ?? 0) }) > 32 << 20
        { projectedFrames.removeFirst() }
    }

}
