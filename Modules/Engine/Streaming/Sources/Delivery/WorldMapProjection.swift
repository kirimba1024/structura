import Foundation
import MapsCore
import Meshing
import QuartzCore
import WorldModel

extension WorldMap {
    package func projected(_ request: MapProjectionRequest) async {
        let geometry = request.geometry
        let view = request.view
        let ticket = request.ticket
        let includeMarkers = request.includeMarkers
        let started = ProcessInfo.processInfo.systemUptime
        let published = metrics.published
        requestStartedAt[ticket] = started
        metrics.requests += 1
        metrics.active += 1
        metrics.sourceMilliseconds = nil
        metrics.rasterMilliseconds = nil
        defer {
            requestStartedAt[ticket] = nil
            metrics.active -= 1
            if metrics.published == published { metrics.discarded += 1 }
        }
        let points = geometry.columns
        let projectionSources: (signature: UInt64, fingerprints: [ColumnAddress: UInt32], recovered: [ColumnAddress: ChunkColumn])?
        do {
            projectionSources = localPresentation && geometry.mode != .surface ? try await store.projectionCartography(points) : nil
        } catch {
            if !Task.isCancelled, ticket == self.ticket { await store.reportMapIssue(MapIssue(error)) }
            return
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        let records = await store.recordsCartography
        let visitedOnly = localPresentation || records
        let storeRevision: UInt64 =
            if let projectionSources { projectionSources.signature } else if !visitedOnly {
                await store.cachedRevision
            } else if geometry.mode == .surface { 0 } else { await store.cartographySignature(points) }
        let dependencies = request.dependencies
        let span = max(geometry.bounds.dimensions[geometry.projection.horizontalAxis], geometry.bounds.dimensions[geometry.projection.verticalAxis])
        let needsMarkers = includeMarkers && (localPresentation || span <= 528)
        let surfaceOverview = (visitedOnly || geometry.step > 1 && span > 528) && geometry.mode == .surface && geometry.projection == .top ? overview : nil
        let surfaceVersions: MapSurfaceVersions?
        if let surfaceOverview {
            guard let versions = await surfaceOverview.surfaceVersions(in: points) else { return }
            surfaceVersions = versions
        } else {
            surfaceVersions = nil
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        if var frame = projections.frame(geometry, dependencies: dependencies, sourceRevision: storeRevision, surfaceVersions: surfaceVersions) {
            frame.revision = ticket
            frame.documentRevision = view.revision
            if needsMarkers, !frame.hasEntityMarkers {
                let entities = await store.cartographyEntities(points, view: view)
                let (markers, images) = await markers(entities, geometry: geometry)
                guard !Task.isCancelled, ticket == self.ticket else { return }
                frame.entities = markers
                frame.icons = images
                frame.hasEntityMarkers = true
                projections.remember(frame, geometry: geometry, dependencies: dependencies, sourceRevision: storeRevision, surfaceVersions: surfaceVersions)
            }
            guard !Task.isCancelled, ticket == self.ticket else { return }
            await deliver(frame)
            return
        }
        if let surfaceOverview {
            var projectionGeometry = geometry
            projectionGeometry.step = max(geometry.step, (span + geometry.width - 1) / geometry.width)
            let rasterStarted = ProcessInfo.processInfo.systemUptime
            guard let surface = await surfaceOverview.projectSurface(projectionGeometry, columns: points, view: view, revision: ticket),
                !Task.isCancelled, ticket == self.ticket
            else { return }
            metrics.rasterMilliseconds = (ProcessInfo.processInfo.systemUptime - rasterStarted) * 1000
            var frame = surface.frame
            frame.dependencies = dependencies
            if needsMarkers, frame.isComplete {
                let entities = await store.cartographyEntities(points, view: view)
                let (markers, images) = await markers(entities, geometry: geometry)
                guard !Task.isCancelled, ticket == self.ticket else { return }
                frame.entities = markers
                frame.icons = images
                frame.hasEntityMarkers = true
            }
            if frame.isComplete {
                projections.remember(frame, geometry: geometry, dependencies: dependencies, sourceRevision: storeRevision, surfaceVersions: surface.versions)
            }
            await deliver(frame)
            return
        }
        let addresses = Set(points)
        let created = view.created.filter { addresses.contains($0.key) }
        let sourceFingerprints: [ColumnAddress: UInt32]? =
            if let projectionSources { projectionSources.fingerprints } else if localPresentation {
                await store.cartographyFingerprints(points)
            } else { nil }
        let fingerprints = sourceFingerprints?.merging(created.mapValues(\.fingerprint)) { _, new in new }
        let recovered = projectionSources?.recovered ?? [:]
        var plan: MapRasterCache.Plan?
        let prepared: [ColumnAddress: ChunkColumn]
        let sourceStarted = ProcessInfo.processInfo.systemUptime
        do {
            let needed: [ColumnAddress]
            if let fingerprints, geometry.step == 1 {
                let rasters = projections.rasters
                let materials = materials
                plan = try await compute.runCancellable { check in
                    try rasters.prepare(geometry, fingerprints: fingerprints, view: view, materials: materials, check: check)
                }
                needed = plan!.neededColumns
            } else {
                needed = points
            }
            let ready = fingerprints.map { fingerprints in needed.filter { fingerprints[$0] != nil } } ?? needed
            let remaining = ready.filter { recovered[$0] == nil }
            var columns = try await store.cartographyColumns(remaining)
            for address in needed {
                if let column = created[address] ?? recovered[address] { columns[address] = column }
            }
            prepared = columns
        } catch {
            if !Task.isCancelled, ticket == self.ticket { await store.reportMapIssue(MapIssue(error)) }
            return
        }
        metrics.sourceMilliseconds = (ProcessInfo.processInfo.systemUptime - sourceStarted) * 1000
        var columns = prepared.mapValues { view.column($0) }
        let center = geometry.bounds.lower.vector + (geometry.bounds.upper.vector - geometry.bounds.lower.vector) / 2
        let missing = (visitedOnly ? [] : points.filter { columns[$0] == nil }).sorted {
            let a = abs(Double($0.x * 16 + 8) - center.x) + abs(Double($0.z * 16 + 8) - center.z)
            let b = abs(Double($1.x * 16 + 8) - center.x) + abs(Double($1.z * 16 + 8) - center.z)
            return a == b ? $0 < $1 : a < b
        }
        var loaded = fingerprints.map { Set($0.keys).union(columns.keys).count } ?? columns.count
        var lastPublish = CACurrentMediaTime()
        if !columns.isEmpty, !missing.isEmpty {
            await publishProjection(
                MapProjectionPublication(request: request, columns: columns, loaded: loaded, total: points.count, complete: false),
                sourceRevision: storeRevision)
        }
        let store = store
        await withTaskGroup(of: (ColumnAddress, ChunkColumn?, MapIssue?).self) { group in
            var next = 0
            func schedule(_ address: ColumnAddress) {
                group.addTask {
                    do { return (address, try await store.read(address) ?? view.created[address], nil) } catch {
                        return (address, view.created[address], MapIssue(error, at: address))
                    }
                }
            }
            while next < min(4, missing.count) {
                schedule(missing[next])
                next += 1
            }
            for await (address, column, issue) in group {
                guard !Task.isCancelled, ticket == self.ticket else {
                    group.cancelAll()
                    return
                }
                if let issue { await store.reportMapIssue(issue) }
                if let column { columns[address] = view.column(column) }
                loaded += 1
                if next < missing.count {
                    schedule(missing[next])
                    next += 1
                }
                let now = CACurrentMediaTime()
                if loaded < points.count, now - lastPublish >= 0.05 || loaded == 1, !columns.isEmpty {
                    await publishProjection(
                        MapProjectionPublication(request: request, columns: columns, loaded: loaded, total: points.count, complete: false),
                        sourceRevision: storeRevision)
                    lastPublish = CACurrentMediaTime()
                }
            }
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        await publishProjection(
            MapProjectionPublication(
                request: request, columns: columns, loaded: loaded, total: points.count, complete: true, fingerprints: fingerprints, plan: plan),
            sourceRevision: storeRevision)
    }

    private func publishProjection(_ publication: MapProjectionPublication, sourceRevision: UInt64) async {
        let request = publication.request
        let geometry = request.geometry
        let view = request.view
        let ticket = request.ticket
        let includeMarkers = request.includeMarkers
        let columns = publication.columns
        let loaded = publication.loaded
        let total = publication.total
        let complete = publication.complete
        let fingerprints = publication.fingerprints
        let plan = publication.plan
        guard !Task.isCancelled, ticket == self.ticket else { return }
        let captured = columns
        let materials = materials
        let surfaces = surfaces
        let rasters = projections.rasters
        let tiles = tileCache
        let local = localPresentation
        let started = ProcessInfo.processInfo.systemUptime
        let result: MapRasterProduct
        do {
            result = try await compute.runCancellable { check in
                if local, geometry.step == 1 {
                    return try rasters.build(
                        geometry, columns: captured, view: view, materials: materials, fingerprints: fingerprints, plan: plan, tiles: tiles, check: check)
                }
                if geometry.projection.depthAxis == 1 {
                    return MapRasterProduct(
                        raster: try surfaces.build(geometry, columns: captured, view: view, materials: materials, check: check), textures: nil)
                }
                return MapRasterProduct(raster: try MapProjectionRaster.build(geometry, columns: captured, materials: materials, check: check), textures: nil)
            }
        } catch {
            if !Task.isCancelled, ticket == self.ticket { await store.reportMapIssue(MapIssue(error)) }
            return
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        metrics.rasterMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let raster = geometry.mode == .projection ? result.raster.resolvedSurface() : result.raster
        let profile =
            geometry.projection.verticalAxis == 1
            ? try? await compute.run { MapHeightProfile(raster, geometry: geometry) } : nil
        let extent = max(geometry.width, geometry.height)
        let scale = !localPresentation && complete && geometry.step == 1 ? [8, 4, 2, 1].first { extent * $0 <= 1536 } ?? 1 : 1
        let pixels =
            scale == 1
            ? raster.pixels
            : (try? await compute.runCancellable { check in
                try MapTextureRaster.build(
                    raster, geometry: geometry, columns: captured, materials: materials, scale: scale, check: check)
            }) ?? raster.pixels
        guard !Task.isCancelled, ticket == self.ticket else { return }
        var frame = MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: pixels, loaded: loaded,
            total: total, revision: ticket, geometry: geometry,
            depths: raster.depths, terrainHeights: raster.terrainHeights, isComplete: complete, isApproximate: geometry.step > 1,
            occupiedHeight: raster.occupiedHeight(in: geometry),
            heightProfile: profile,
            pixelScale: pixels.count == raster.pixels.count ? 1 : scale,
            known: raster.known, coverage: MapCoverage.rectangles(raster.known, width: geometry.width, height: geometry.height),
            documentRevision: view.revision, dependencies: request.dependencies)
        if localPresentation, complete {
            frame.textures = result.textures
            if frame.pixelScale == 1 { frame.rasterLayout = result.layout }
        }
        frame.hasEntityMarkers = complete && includeMarkers && columns.values.allSatisfy { $0.entities.isEmpty }
        if complete, includeMarkers {
            let entities =
                localPresentation ? await store.cartographyEntities(geometry.columns, view: view) : columns.keys.sorted().flatMap { columns[$0]!.entities }
            let (markers, images) = await markers(entities, geometry: geometry)
            frame.hasEntityMarkers = true
            frame.entities = markers
            frame.icons = images
        }
        guard !Task.isCancelled, ticket == self.ticket else { return }
        if complete { projections.remember(frame, geometry: geometry, dependencies: request.dependencies, sourceRevision: sourceRevision) }
        await deliver(frame)
    }
}
