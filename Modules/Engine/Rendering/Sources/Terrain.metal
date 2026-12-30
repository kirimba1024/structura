#include <metal_stdlib>
#include "../../RenderStyle/include/RenderStyle.h"
using namespace metal;

constant bool terrainClipping [[function_constant(0)]];
constant bool terrainMasking [[function_constant(1)]];
constant bool terrainGrid [[function_constant(2)]];
constant bool orderedGeometry [[function_constant(3)]];
constant bool entityMaskOnly [[function_constant(4)]];
constant bool usesClipping = !is_function_constant_defined(terrainClipping) || terrainClipping;
constant bool usesMasking = !is_function_constant_defined(terrainMasking) || terrainMasking;
constant bool usesGrid = !is_function_constant_defined(terrainGrid) || terrainGrid;
constant bool usesOrder = is_function_constant_defined(orderedGeometry) && orderedGeometry;
constant bool writesEntityMask = is_function_constant_defined(entityMaskOnly) && entityMaskOnly;

typedef RenderTerrainQuad Quad;
typedef RenderModelQuad ModelQuad;
typedef RenderPartTransform BillboardTransform;
typedef RenderCameraFrame CameraFrame;
float4 projectPoint(float3 relative, constant CameraFrame &camera) {
    float depth = dot(relative, camera.forward.xyz);
    float2 screen = float2(dot(relative, camera.right.xyz) * camera.projection.x, dot(relative, camera.up.xyz) * camera.projection.y);
    return (camera.flags & RenderOrthographicProjection) != 0 ? float4(screen, 1 - depth * camera.projection.z, 1) : float4(screen, camera.projection.z, depth);
}
float fragmentFog(float4 position, constant CameraFrame &camera) {
    bool parallel = (camera.flags & RenderOrthographicProjection) != 0;
    if (!parallel && position.z <= 0) {
        return 1;
    }
    float depth = parallel ? (1 - position.z) / camera.projection.z : camera.projection.z / position.z;
    float2 plane = (position.xy * 2 / max(camera.viewport.xy, float2(1)) - 1) / camera.projection.xy;
    float3 point = float3(parallel ? plane : plane * depth, depth);
    float3 squaredAxes = float3(dot(camera.right.xyz, camera.right.xyz), dot(camera.up.xyz, camera.up.xyz), dot(camera.forward.xyz, camera.forward.xyz));
    float distance = sqrt(dot(point * point, 1 / squaredAxes));
    return saturate(max(0.0, distance - camera.fogStart) * camera.fog.w);
}
float3 foggedSurfaceColor(float3 color, float4 position, constant CameraFrame &camera, uint flags) {
    if (camera.fog.w > 0) {
        float fog = fragmentFog(position, camera);
        return (flags & RenderSurfaceFadeFog) != 0 ? color * (1 - fog) : mix(color, camera.fog.rgb, fog);
    }
    return color;
}
float3 worldFallbackLight(constant CameraFrame &camera, constant float4 *lightmap) {
    return (camera.flags & RenderOverworldSkyFallback) != 0 ? lightmap[0xf0].rgb : float3(RenderFallbackLight(camera.flags, camera.daylightLevel));
}
float3 sampledFaceLight(uint light, float2 uv, constant float4 *lightmap) {
    return mix(mix(lightmap[RenderCornerLight(light, 0)].rgb, lightmap[RenderCornerLight(light, 1)].rgb, uv.x),
               mix(lightmap[RenderCornerLight(light, 3)].rgb, lightmap[RenderCornerLight(light, 2)].rgb, uv.x), uv.y);
}
struct RasterVertex {
    float4 position [[position]];
    float clipping [[clip_distance, function_constant(usesClipping)]][8];
    float2 uv;
    float4 tintFog;
    float2 gridCoordinate [[function_constant(usesGrid)]];
    float3 maskPoint [[function_constant(usesMasking)]];
    uint material [[flat]];
};
struct RasterFragment {
    float4 position [[position]];
    float2 uv;
    float4 tintFog;
    float2 gridCoordinate [[function_constant(usesGrid)]];
    float3 maskPoint [[function_constant(usesMasking)]];
    uint material [[flat]];
};

vertex RasterVertex terrainVertex(uint vertexID [[vertex_id]], const device Quad *quads [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                  constant float4 &origin [[buffer(2)]], const device ModelQuad *models [[buffer(3)]],
                                  constant float4 &maskOffset [[buffer(4)]], constant float4 *lightmap [[buffer(5)]],
                                  const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint instance = usesOrder ? order[vertexID / 4] : vertexID / 4;
    vertexID %= 4;
    constexpr float2 corners[4] = {float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 1)};
    Quad quad = quads[instance];
    uint corner = RenderTerrainCorner(quad.surface, vertexID);
    uint face = (quad.surface >> RenderTerrainFaceShift) & RenderTerrainFaceMask;
    float3 block = float3(RenderPositionX(quad.position), RenderPositionY(quad.position), RenderPositionZ(quad.position));
    uint surface = RenderSurfaceFlagsForTerrain(quad.surface >> RenderTerrainKindShift);
    if (quad.shape == 0 && face < 6 && (surface & RenderSurfaceTwoSided) != 0) {
        uint axis = face / 2;
        float3 plane = block + float(face & 1u) + origin.xyz;
        if (origin.w != 0) {
            plane.xz -= camera.gridOffset;
        }
        float direction = (camera.flags & RenderOrthographicProjection) != 0 ? camera.forward[axis] : plane[axis];
        if ((direction > 0) == ((face & 1u) != 0)) {
            corner ^= axis == 1 ? 3u : 1u;
        }
    }
    float2 uv = corners[corner];
    bool clipped = RenderIsFaceClip(quad.shape) != 0;
    if (clipped) {
        uv = RenderFaceClipLightUV(quad.shape, corner);
    }
    float2 lightUV = uv;
    float3 point;
    switch (face) {
        case 0:
            point = float3(0, uv.y, uv.x);
            break;
        case 1:
            point = float3(1, uv.y, 1 - uv.x);
            break;
        case 2:
            point = float3(uv.x, 0, uv.y);
            break;
        case 3:
            point = float3(uv.x, 1, 1 - uv.y);
            break;
        case 4:
            point = float3(1 - uv.x, uv.y, 0);
            break;
        case 5:
            point = float3(uv.x, uv.y, 1);
            break;
        case 6:
            point = float3(uv.x, uv.y, uv.x);
            break;
        default:
            point = float3(1 - uv.x, uv.y, uv.x);
            break;
    }
    float shade = RenderFaceShade(face);
    uv.y = 1 - uv.y;
    if ((quad.shape & (RenderFluidShape | RenderMergedShape)) == RenderFluidShape) {
        uint corner = uint(point.x > 0.5) + uint(point.z > 0.5) * 2;
        point.y *= float((quad.shape >> (corner * RenderFluidCornerBits)) & RenderFluidCornerMask) / float(RenderFluidCornerMask);
        uv = RenderFluidUV(quad.shape, quad.surface, face, point.x, point.y, point.z, uv);
    } else if ((quad.shape & RenderMergedShape) != 0) {
        float u = float(RenderMergedWidth(quad.shape)), v = float(RenderMergedHeight(quad.shape));
        point *= face < 2 ? float3(1, v, u) : face < 4 ? float3(u, 1, v) : float3(u, v, 1);
        uv *= float2(u, v);
        if ((quad.shape & RenderLegacyWaterFlag) != 0) {
            point.y *= RenderLegacyWaterHeight;
        }
        if ((quad.shape & RenderMergedFluidFlag) != 0) {
            point.y *= float((quad.shape >> RenderMergedFluidHeightShift) & RenderFluidCornerMask) / float(RenderFluidCornerMask);
        }
    } else if (!clipped && quad.shape >= RenderModelShapeOffset) {
        float4 modelPoint = models[quad.shape - RenderModelShapeOffset].positions[corner];
        point = modelPoint.xyz;
        shade = modelPoint.w;
        uv = models[quad.shape - RenderModelShapeOffset].uvs[corner];
    }
    if (quad.shape == RenderLegacyWaterShape) {
        point.y *= RenderLegacyWaterHeight;
    }
    float3 relative = block + point + origin.xyz;
    if (origin.w != 0) {
        if (quad.shape == 0) {
            relative.xz = float2(int2(block.xz + point.xz) + int2(origin.xz));
        }
        relative.xz -= camera.gridOffset;
    }
    RasterVertex out;
    out.position = projectPoint(relative, camera);
    if (usesClipping) {
        out.clipping[0] = dot(relative, camera.clip.xyz) + camera.clip.w;
        out.clipping[1] = dot(relative, camera.clip2.xyz) + camera.clip2.w;
        for (uint axis = 0; axis < 3; axis++) {
            out.clipping[2 + axis * 2] = camera.isolationEnabled != 0 ? relative[axis] - camera.isolationLower[axis] : 1;
            out.clipping[3 + axis * 2] = camera.isolationEnabled != 0 ? camera.isolationUpper[axis] - relative[axis] : 1;
        }
    }
    if (usesMasking) {
        float3 owner = block;
        if ((quad.shape & RenderMergedShape) != 0 && (quad.shape & (RenderFluidShape | RenderMergedShape)) != RenderFluidShape) {
            constexpr float3 inward[8] = {float3(0.001, 0, 0), float3(-0.001, 0, 0), float3(0, 0.001, 0), float3(0, -0.001, 0),
                                          float3(0, 0, 0.001), float3(0, 0, -0.001), float3(0),           float3(0)};
            owner += point + inward[face];
        }
        out.maskPoint = owner + maskOffset.xyz;
    }
    if (usesGrid) {
        out.gridCoordinate = relative.xz + camera.gridOffset;
    }
    out.uv = uv;
    out.material =
        (quad.surface & RenderTextureMask) | (((quad.surface >> RenderTerrainKindShift) & (RenderMaterialKindMask | RenderPreserveTextureAlpha)) << 16);
    out.tintFog = float4(float3(quad.tint & 255, (quad.tint >> 8) & 255, (quad.tint >> 16) & 255) / 255.0, 0);
    uint shading = camera.flags;
    float ambient = (quad.shape & RenderFluidShape) != 0 || (shading & RenderDisableAmbientOcclusion) != 0
                        ? 1.0
                        : 1.0 - float((quad.surface >> (RenderAmbientShift + corner * RenderAmbientBits)) & RenderAmbientMask) * RenderAmbientStep;
    float3 light;
    if ((shading & RenderSavedLighting) != 0 && (quad.surface & RenderTerrainSavedLight) != 0) {
        light = clipped ? sampledFaceLight(quad.light, lightUV, lightmap) : lightmap[RenderCornerLight(quad.light, corner)].rgb;
    } else {
        light = worldFallbackLight(camera, lightmap);
    }
    out.tintFog.rgb *= ((shading & RenderDisableFaceShading) != 0 ? 1.0 : shade) * ambient * light;
    return out;
}

bool previewMaskContains(int3 key, const device int4 *slots, uint size, uint tag) {
    if (size == 0) {
        return false;
    }
    uint hash = (uint(key.x) * 73856093u) ^ (uint(key.y) * 19349663u) ^ (uint(key.z) * 83492791u) ^ (tag - 1u);
    uint index = hash & (size - 1);
    while (slots[index].w != 0) {
        if (slots[index].w == int(tag) && all(slots[index].xyz == key)) {
            return true;
        }
        index = (index + 1) & (size - 1);
    }
    return false;
}

bool previewReplaces(float3 point, const device int4 *slots, uint size, constant int4 *offsets) {
    if (size == 0) {
        return false;
    }
    int3 key = int3(floor(point));
    return previewMaskContains(key + offsets[0].xyz, slots, size, 1u) || (offsets[1].w != 0 && previewMaskContains(key + offsets[1].xyz, slots, size, 2u));
}

float4 portalColor(float2 position, constant CameraFrame &camera, uint4 frames, texture2d<float> sky, texture2d<float> surface) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    float2 uv = position / max(camera.viewport.xy, float2(1));
    uv.y = 1 - uv.y;
    RenderPoint tint = RenderPortalColor(0);
    float3 color = sky.sample(pixelSampler, uv).rgb * float3(tint.x, tint.y, tint.z);
    uint layers = frames.w == RenderGatewayTexture ? RenderGatewayLayers : RenderPortalLayers;
    for (uint layer = 0; layer < layers; layer++) {
        float2 coordinates = RenderPortalCoordinates(uv.x, uv.y, layer + 1, as_type<float>(frames.z));
        tint = RenderPortalColor(layer);
        color += surface.sample(pixelSampler, coordinates).rgb * float3(tint.x, tint.y, tint.z);
    }
    return float4(color, 1);
}

float4 mipTile(texture2d_array<float> tiles, texture2d_array<float> blendTiles, float2 uv, uint layer, uint flags, uint surface) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    constexpr sampler mipSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    if ((surface & RenderSurfaceMipmap) == 0) {
        return tiles.sample(pixelSampler, uv, layer);
    }
    uint blendLayer = flags >> RenderBlendMipmapShift;
    return (surface & RenderSurfaceBlend) != 0 && blendLayer != 0 ? blendTiles.sample(mipSampler, uv, blendLayer - 1) : tiles.sample(mipSampler, uv, layer);
}

float4 animatedTile(texture2d_array<float> tiles, texture2d_array<float> blendTiles, const device uint4 *animation, uint4 frames, float2 uv, uint surface) {
    float4 color = mipTile(tiles, blendTiles, uv, frames.x, animation[frames.x].w, surface);
    if (frames.z != 0) {
        color = mix(color, mipTile(tiles, blendTiles, uv, frames.y, animation[frames.y].w, surface), as_type<float>(frames.z));
    }
    return color;
}

fragment float4 terrainFragment(RasterFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d_array<float> tiles [[texture(0)]],
                                texture2d_array<float> blendTiles [[texture(7)]], texture2d<float> portalSky [[texture(5)]],
                                texture2d<float> portalSurface [[texture(6)]], const device uint4 *animation [[buffer(0)]],
                                constant CameraFrame &camera [[buffer(1)]], const device int4 *mask [[buffer(2)]], constant uint &maskSize [[buffer(3)]],
                                constant int4 *maskOffsets [[buffer(4)]]) {
    if (usesMasking && all(abs(in.maskPoint) < 1e10) && previewReplaces(in.maskPoint, mask, maskSize, maskOffsets)) {
        discard_fragment();
    }
    uint surface = RenderSurfaceFlagsForTerrain((in.material >> 16) & 7u);
    if ((surface & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    uint4 frames = animation[in.material & 65535];
    bool portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
    float4 color =
        portal ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface) : animatedTile(tiles, blendTiles, animation, frames, in.uv, surface);
    if (color.a < RenderSurfaceAlphaCutoff(surface)) {
        discard_fragment();
    }
    if ((frames.w & RenderTextureKindMask) == 0) {
        color.rgb *= in.tintFog.rgb;
    }
    if (usesGrid && (camera.flags & RenderShowSurfaceGrid) != 0) {
        float2 cell = fract(in.gridCoordinate / 16.0) * 16.0;
        float2 width = fwidth(in.gridCoordinate);
        float2 edge = select(float2(1.0), min(cell, 16.0 - cell) / max(width, float2(0.0001)), width > float2(0.0001));
        color.rgb *= 1.0 - 0.3 * (1.0 - smoothstep(0.0, 1.0, min(edge.x, edge.y)));
    }
    color.rgb = foggedSurfaceColor(color.rgb, in.position, camera, surface);
    color.a = RenderSurfaceOpacity(color.a, surface);
    return color;
}

typedef RenderObjectQuad ObjectQuad;

float3 billboardPoint(float3 point, uint index, const device BillboardTransform *billboards) {
    if (index == 0) {
        return point;
    }
    return RenderBillboardPoint(float4(point, 1), billboards[index - 1]).xyz;
}

struct ObjectVertex {
    float4 position [[position]];
    float clipping [[clip_distance, function_constant(usesClipping)]][8];
    float2 uv;
    float4 tintFog;
    float3 light;
    float opacity;
    float3 maskPoint [[function_constant(usesMasking)]];
    uint material [[flat]];
};
struct ObjectFragment {
    float4 position [[position]];
    float2 uv;
    float4 tintFog;
    float3 light;
    float opacity;
    float3 maskPoint [[function_constant(usesMasking)]];
    uint material [[flat]];
};

vertex ObjectVertex objectVertex(uint vertexID [[vertex_id]], const device ObjectQuad *quads [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                 constant float4 &origin [[buffer(2)]], const device BillboardTransform *billboards [[buffer(3)]],
                                 constant float4 &maskOffset [[buffer(4)]], constant float4 *lightmap [[buffer(5)]],
                                 const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint instance = usesOrder ? order[vertexID / 4] : vertexID / 4;
    vertexID %= 4;
    ObjectQuad quad = quads[instance];
    uint index = vertexID, tint = quad.material.x;
    float4 point = quad.geometry.positions[index];
    float3 relative = billboardPoint(point.xyz, RenderObjectBillboardIndex(quad.material.y), billboards) + origin.xyz;
    ObjectVertex out;
    out.position = projectPoint(relative, camera);
    uint shading = camera.flags;
    bool hidden = (shading & RenderHideCreatures) != 0 && (quad.material.z & RenderObjectCreature) != 0;
    if (usesClipping) {
        out.clipping[0] = hidden ? -1.0 : dot(relative, camera.clip.xyz) + camera.clip.w;
        out.clipping[1] = hidden ? -1.0 : dot(relative, camera.clip2.xyz) + camera.clip2.w;
        for (uint axis = 0; axis < 3; axis++) {
            out.clipping[2 + axis * 2] = camera.isolationEnabled != 0 ? relative[axis] - camera.isolationLower[axis] : 1;
            out.clipping[3 + axis * 2] = camera.isolationEnabled != 0 ? camera.isolationUpper[axis] - relative[axis] : 1;
        }
    }
    uint owner = quad.material.w;
    if (usesMasking) {
        out.maskPoint = (quad.material.z & RenderObjectCreature) != 0
                            ? float3(1e20)
                            : float3(RenderPositionX(owner), RenderPositionY(owner), RenderPositionZ(owner)) + maskOffset.xyz;
    }
    out.uv = quad.geometry.uvs[index];
    out.material = RenderObjectSurfaceFlags(quad.material.y, quad.material.z) | (quad.material.z & 0xffff0000u);
    out.opacity = RenderObjectOpacity(quad.material.z, quad.material.w);
    out.tintFog = float4(float3(tint & 255, (tint >> 8) & 255, (tint >> 16) & 255) / 255.0, 0);
    bool emissive = (out.material & RenderSurfaceEmissive) != 0;
    out.light = emissive                                                                                  ? float3(1)
                : (shading & RenderSavedLighting) != 0 && (quad.material.z & RenderObjectSavedLight) != 0 ? lightmap[tint >> 24].rgb
                                                                                                          : worldFallbackLight(camera, lightmap);
    out.tintFog.rgb *= ((out.material & RenderSurfaceUnshaded) != 0 || (shading & RenderDisableFaceShading) != 0 ? 1.0 : point.w);
    return out;
}

fragment float4 objectFragment(ObjectFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d<float> atlas [[texture(0)]],
                               texture2d_array<float> tiles [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                               texture2d<float> portalSurface [[texture(6)]], texture2d_array<float> blendTiles [[texture(7)]],
                               const device uint4 *animation [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]], const device int4 *mask [[buffer(2)]],
                               constant uint &maskSize [[buffer(3)]], constant int4 *maskOffsets [[buffer(4)]]) {
    if ((in.material & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    if (usesMasking && all(abs(in.maskPoint) < 1e10) && previewReplaces(in.maskPoint, mask, maskSize, maskOffsets)) {
        discard_fragment();
    }
    constexpr sampler pixelSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint layer = in.material >> 16;
    float4 color;
    bool portal = false;
    if (layer == 0) {
        color = atlas.sample(pixelSampler, in.uv);
    } else {
        uint4 frames = animation[layer - 1];
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        color = portal ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                       : animatedTile(tiles, blendTiles, animation, frames, in.uv, in.material);
    }
    color.a *= in.opacity;
    if (color.a < RenderSurfaceAlphaCutoff(in.material)) {
        discard_fragment();
    }
    if (!portal) {
        color.rgb *= in.tintFog.rgb;
    }
    color.rgb *= in.light;
    color.rgb = foggedSurfaceColor(color.rgb, in.position, camera, in.material);
    return float4(color.rgb, RenderSurfaceOpacity(color.a, in.material));
}

typedef RenderSelectionUniforms SelectionUniforms;
enum { StructureGuideDash = 2 };
struct SelectionVertex {
    float4 position [[position]];
    float4 color;
    float dashed [[flat]];
    float dashDistance [[center_no_perspective]];
};

float4 projectEdgePoint(float3 point, float3 other, constant CameraFrame &camera) {
    if ((camera.flags & RenderOrthographicProjection) == 0) {
        float depth = dot(point, camera.forward.xyz), otherDepth = dot(other, camera.forward.xyz);
        if (depth < 0.101) {
            if (otherDepth < 0.101) {
                return float4(0, 0, -1, 1);
            }
            point = mix(point, other, (0.101 - depth) / (otherDepth - depth));
        }
    }
    return projectPoint(point, camera);
}

vertex SelectionVertex selectionVertex(uint id [[vertex_id]], constant SelectionUniforms &box [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]]) {
    constexpr uint edges[24] = {0, 1, 0, 2, 0, 4, 1, 3, 1, 5, 2, 3, 2, 6, 3, 7, 4, 5, 4, 6, 5, 7, 6, 7};
    constexpr uint faces[36] = {0, 2, 3, 0, 3, 1, 4, 5, 7, 4, 7, 6, 0, 4, 6, 0, 6, 2, 1, 3, 7, 1, 7, 5, 0, 1, 5, 0, 5, 4, 2, 6, 7, 2, 7, 3};
    uint corner = box.filled != 0 ? faces[id] : edges[id];
    float3 point = mix(box.lower.xyz, box.upper.xyz, float3(corner & 1, (corner >> 1) & 1, (corner >> 2) & 1));
    SelectionVertex out;
    out.color = box.color;
    out.dashed = box.filled == 0 ? float(box.dashed) : 0;
    out.dashDistance = 0;
    if (box.filled == 0) {
        uint peer = edges[id ^ 1u];
        float3 other = mix(box.lower.xyz, box.upper.xyz, float3(peer & 1, (peer >> 1) & 1, (peer >> 2) & 1));
        out.position = projectEdgePoint(point, other, camera);
        if ((id & 1u) != 0 && out.dashed > 0) {
            float4 first = projectEdgePoint(other, point, camera);
            out.dashDistance = length((out.position.xy / out.position.w - first.xy / first.w) * camera.viewport.xy) * 0.5;
        }
    } else {
        out.position = projectPoint(point, camera);
    }
    return out;
}

fragment float4 selectionFragment(SelectionVertex in [[stage_in]]) {
    if (in.dashed > 0 && fmod(in.dashDistance, 14.0) > 8.0) {
        if (in.dashed == StructureGuideDash) {
            return float4(0.035, 0.05, 0.06, 0.93);
        }
        discard_fragment();
    }
    return in.color;
}

SelectionVertex edgeRibbon(float3 a, float3 b, uint corner, float4 color, float width, constant CameraFrame &camera) {
    SelectionVertex out;
    float4 p = projectEdgePoint(a, b, camera), q = projectEdgePoint(b, a, camera);
    float2 delta = (q.xy / q.w - p.xy / p.w) * camera.viewport.xy;
    float length = max(0.001, metal::length(delta));
    float2 normal = float2(-delta.y, delta.x) / length * width / max(camera.viewport.xy, float2(1));
    constexpr uint endpoints[6] = {0, 1, 1, 0, 1, 0};
    constexpr float sides[6] = {-1, -1, 1, -1, 1, 1};
    out.position = endpoints[corner] == 0 ? p : q;
    out.position.xy += normal * sides[corner] * out.position.w;
    out.color = color;
    out.dashed = 0;
    out.dashDistance = 0;
    return out;
}

vertex SelectionVertex outlineVertex(uint id [[vertex_id]], constant SelectionUniforms &box [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                     constant float &width [[buffer(4)]]) {
    constexpr uint edges[24] = {0, 1, 0, 2, 0, 4, 1, 3, 1, 5, 2, 3, 2, 6, 3, 7, 4, 5, 4, 6, 5, 7, 6, 7};
    uint a = edges[(id / 6) * 2], b = edges[(id / 6) * 2 + 1];
    float3 lo = box.lower.xyz, hi = box.upper.xyz;
    float3 first = mix(lo, hi, float3(a & 1, (a >> 1) & 1, (a >> 2) & 1));
    float3 second = mix(lo, hi, float3(b & 1, (b >> 1) & 1, (b >> 2) & 1));
    return edgeRibbon(first, second, id % 6, box.color, width, camera);
}

vertex SelectionVertex brushOutlineVertex(uint id [[vertex_id]], const device float4 *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                          constant float4 &color [[buffer(2)]], constant float4 &origin [[buffer(3)]], constant float &width [[buffer(4)]]) {
    float3 a = vertices[(id / 6) * 2].xyz + origin.xyz, b = vertices[(id / 6) * 2 + 1].xyz + origin.xyz;
    return edgeRibbon(a, b, id % 6, color, width, camera);
}

vertex SelectionVertex entityStrokeVertex(uint id [[vertex_id]], uint instance [[instance_id]], const device float4 *bounds [[buffer(0)]],
                                          constant CameraFrame &camera [[buffer(1)]], constant float4 &color [[buffer(2)]],
                                          constant float4 &origin [[buffer(3)]], constant float &width [[buffer(4)]], constant uint &segments [[buffer(5)]]) {
    float3 lower = bounds[instance * 2].xyz, upper = bounds[instance * 2 + 1].xyz;
    float3 center = (lower + upper) * 0.5 + origin.xyz, radius = (upper - lower) * 0.5;
    uint ring = (id / 6) / segments, edge = (id / 6) % segments;
    float a = float(edge) * 2 * M_PI_F / float(segments), b = float(edge + 1) * 2 * M_PI_F / float(segments);
    float3 first = ring == 0 ? float3(cos(a), 0, sin(a)) : ring == 1 ? float3(cos(a), sin(a), 0) : float3(0, cos(a), sin(a));
    float3 second = ring == 0 ? float3(cos(b), 0, sin(b)) : ring == 1 ? float3(cos(b), sin(b), 0) : float3(0, cos(b), sin(b));
    return edgeRibbon(center + first * radius, center + second * radius, id % 6, color, width, camera);
}

typedef RenderPreviewVertex PreviewInput;
struct PreviewOutput {
    float4 position [[position]];
    float clipping [[clip_distance]][8];
    float2 uv;
    float4 color;
    int layer [[flat]];
    uint erase [[flat]];
    uint surfaceFlags [[flat]];
};
struct PreviewFragment {
    float4 position [[position]];
    float2 uv;
    float4 color;
    int layer [[flat]];
    uint erase [[flat]];
    uint surfaceFlags [[flat]];
};

PreviewOutput previewOutput(PreviewInput input, constant CameraFrame &camera, float4 origin, const device BillboardTransform *billboards, float3 light) {
    float3 point = input.pointShade.xyz;
    uint billboardIndex = RenderPreviewBillboard(input.reference);
    point = billboardPoint(point, billboardIndex, billboards);
    float3 relative = point + origin.xyz;
    if (camera.previewRotation.z != 1 || camera.previewRotation.w != 0) {
        float2 offset = relative.xz - camera.previewRotation.xy;
        relative.xz = camera.previewRotation.xy + float2(offset.x * camera.previewRotation.z + offset.y * camera.previewRotation.w,
                                                         -offset.x * camera.previewRotation.w + offset.y * camera.previewRotation.z);
    }
    PreviewOutput out;
    out.position = projectPoint(relative, camera);
    out.clipping[0] = dot(relative, camera.clip.xyz) + camera.clip.w;
    out.clipping[1] = dot(relative, camera.clip2.xyz) + camera.clip2.w;
    for (uint axis = 0; axis < 3; axis++) {
        out.clipping[2 + axis * 2] = camera.isolationEnabled != 0 ? relative[axis] - camera.isolationLower[axis] : 1;
        out.clipping[3 + axis * 2] = camera.isolationEnabled != 0 ? camera.isolationUpper[axis] - relative[axis] : 1;
    }
    out.surfaceFlags = RenderPreviewSurfaceFlags(RenderPreviewVertexFlags(input.style, input.reference));
    out.uv = input.uv;
    out.layer = RenderPreviewTexture(input.style);
    out.erase = RenderPreviewMode(input.reference);
    out.color = input.color;
    out.color.rgb *= ((camera.flags & RenderDisableFaceShading) != 0 ? 1.0 : input.pointShade.w) *
                     ((camera.flags & RenderDisableAmbientOcclusion) != 0 ? 1.0 : RenderPreviewAmbient(input.style));
    if (camera.acceptedPreview > 0) {
        out.erase = out.erase == RenderPreviewRemoved ? RenderPreviewHidden : RenderPreviewCommitted;
    }
    if ((out.surfaceFlags & RenderSurfaceEmissive) == 0) {
        out.color.rgb *= light;
    }
    return out;
}

vertex PreviewOutput previewVertex(uint id [[vertex_id]], const device PreviewInput *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                   constant float4 &origin [[buffer(2)]], const device BillboardTransform *billboards [[buffer(3)]],
                                   const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint source = usesOrder ? order[id / RenderPreviewVertexCount] * RenderPreviewVertexCount + id % RenderPreviewVertexCount : id;
    return previewOutput(vertices[source], camera, origin, billboards, float3(RenderFallbackLight(camera.flags, camera.daylightLevel)));
}

vertex PreviewOutput entityMaskVertex(uint id [[vertex_id]], const device PreviewInput *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                      constant float4 &origin [[buffer(2)]], const device BillboardTransform *billboards [[buffer(3)]],
                                      constant float4 &crop [[buffer(4)]]) {
    PreviewOutput out = previewOutput(vertices[id], camera, origin, billboards, float3(1));
    out.position.xy = out.position.xy * crop.xy + out.position.w * crop.zw;
    return out;
}

vertex PreviewOutput worldPreviewVertex(uint id [[vertex_id]], const device PreviewInput *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                        constant RenderPreviewSpace &space [[buffer(2)]], const device BillboardTransform *billboards [[buffer(3)]],
                                        constant float4 *lightmap [[buffer(5)]], const device uint *order [[buffer(6), function_constant(usesOrder)]],
                                        const device int4 *origins [[buffer(7)]]) {
    uint source = usesOrder ? order[id / RenderPreviewVertexCount] * RenderPreviewVertexCount + id % RenderPreviewVertexCount : id;
    PreviewInput input = vertices[source];
    uint flags = RenderPreviewVertexFlags(input.style, input.reference);
    float3 light;
    if ((flags & RenderSurfaceEmissive) != 0) {
        light = float3(1);
    } else if ((camera.flags & RenderSavedLighting) != 0 && RenderPreviewHasLight(flags) != 0) {
        if (RenderPreviewInterpolatesLight(flags) != 0) {
            const device PreviewInput *face = vertices + RenderPreviewFaceBase(source);
            uint corners = RenderPreviewCornerLights(face[0].reference, face[1].reference, face[2].reference, face[3].reference);
            light = sampledFaceLight(corners, RenderPreviewClippedLightUV(input.uv), lightmap);
        } else {
            light = lightmap[RenderPreviewLightSample(input.reference)].rgb;
        }
    } else {
        light = worldFallbackLight(camera, lightmap);
    }
    int4 faceOrigin = space.origin.w != 0 ? origins[source / RenderPreviewVertexCount] : int4(0);
    return previewOutput(input, camera, RenderPreviewTranslation(space, faceOrigin), billboards, light);
}

fragment float4 modelFragment(PreviewFragment in [[stage_in]], bool frontFacing [[front_facing]], constant CameraFrame &camera [[buffer(1)]],
                              texture2d_array<float> tiles [[texture(0)]], texture2d<float> objects [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                              texture2d<float> portalSurface [[texture(6)]], texture2d_array<float> blendTiles [[texture(7)]],
                              const device uint4 *animation [[buffer(0)]], constant float4 &maskStyle [[buffer(2), function_constant(writesEntityMask)]]) {
    if ((in.surfaceFlags & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    float4 color;
    bool portal = false;
    if (in.layer < 0) {
        constexpr sampler worldSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
        bool worldMask = writesEntityMask && maskStyle.z == 0;
        color = worldMask ? objects.sample(worldSampler, in.uv) : objects.sample(pixelSampler, in.uv);
    } else {
        uint4 frames = animation[in.layer];
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        color = portal ? (writesEntityMask ? float4(1) : portalColor(in.position.xy, camera, frames, portalSky, portalSurface))
                       : animatedTile(tiles, blendTiles, animation, frames, in.uv, in.surfaceFlags);
    }
    color.a *= in.color.a;
    if (color.a < RenderSurfaceAlphaCutoff(in.surfaceFlags)) {
        discard_fragment();
    }
    if (writesEntityMask) {
        if (RenderSurfaceOpacity(color.a, in.surfaceFlags) <= 0) {
            discard_fragment();
        }
        return float4(maskStyle.xy, 0, 1);
    }
    if (!portal) {
        color.rgb *= in.color.rgb;
    }
    color.a = RenderSurfaceOpacity(color.a, in.surfaceFlags);
    return color;
}

float4 entityOutlineStroke(texture2d<float> mask, sampler coverageSampler, float2 point, float2 coverage, float background, float radius, bool selected) {
    if (radius <= 0) {
        return float4(0);
    }
    uint channel = selected ? 0 : 1;
    constexpr float diagonal = 0.70710678f;
    constexpr float2 directions[] = {float2(1, 0), float2(0, 1), float2(diagonal, diagonal), float2(diagonal, -diagonal)};
    float center = coverage[channel];
    float inner = center;
    float outer = center;
    float between = 0;
    for (uint i = 0; i < 4; ++i) {
        float2 step = directions[i] * radius;
        float2 inside = step * (2.0f / 3.0f);
        inner = max(inner, max(mask.sample(coverageSampler, point + inside)[channel], mask.sample(coverageSampler, point - inside)[channel]));
        float a = mask.sample(coverageSampler, point + step)[channel];
        float b = mask.sample(coverageSampler, point - step)[channel];
        outer = max(outer, max(a, b));
        between = max(between, min(a, b));
    }
    float ink = min(inner - center, background) * (1 - between) * (selected ? 1.0f : 0.9f);
    float rim = min(max(outer - inner, 0.0f), background - ink) * (1 - between) * (selected ? 0.95f : 0.8f);
    constexpr float3 dark = float3(0.02, 0.025, 0.02);
    float3 tint = selected ? float3(1, 0.78, 0.055) : float3(1);
    return float4(tint * ink + dark * rim, ink + rim);
}

fragment float4 entityOutlineFragment(float4 position [[position]], texture2d<float> mask [[texture(0)]], constant float4 &parameters [[buffer(0)]]) {
    constexpr sampler coverageSampler(coord::pixel, address::clamp_to_edge, filter::linear);
    float2 point = position.xy - parameters.xy;
    float2 coverage = mask.sample(coverageSampler, point).rg;
    float background = 1 - max(coverage.x, coverage.y);
    if (background <= 0) {
        return float4(0);
    }
    float4 selected = entityOutlineStroke(mask, coverageSampler, point, coverage, background, parameters.z, true);
    float4 hovered = entityOutlineStroke(mask, coverageSampler, point, coverage, background, parameters.w, false);
    return selected + hovered * (1 - selected.a);
}

vertex SelectionVertex guideVertex(uint id [[vertex_id]], const device float4 *points [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]]) {
    float4 point = points[id];
    float3 other = points[id ^ 1u].xyz;
    SelectionVertex out;
    out.position = projectEdgePoint(point.xyz, other, camera);
    out.color = point.w > 0.5 ? float4(0.35, 0.72, 1.0, 0.5) : float4(1.0, 0.88, 0.3, 0.65);
    out.dashed = point.w == RenderGuideStructure ? float(StructureGuideDash) : float(point.w == RenderGuideExpansion);
    out.dashDistance = 0;
    if ((id & 1u) != 0 && out.dashed > 0) {
        float4 first = projectEdgePoint(other, point.xyz, camera);
        out.dashDistance = length((out.position.xy / out.position.w - first.xy / first.w) * camera.viewport.xy) * 0.5;
    }
    if (point.w == RenderGuideGrid) {
        out.color = float4(0.32, 0.43, 0.48, 0.45);
    }
    if (point.w == RenderGuideAxisX) {
        out.color = float4(1.0, 0.3, 0.25, 0.95);
    }
    if (point.w == RenderGuideAxisY) {
        out.color = float4(0.35, 0.95, 0.4, 0.95);
    }
    if (point.w == RenderGuideAxisZ) {
        out.color = float4(0.3, 0.65, 1.0, 0.95);
    }
    if (point.w == RenderGuideStructure) {
        out.color = float4(0.86, 0.90, 0.92, 0.94);
    }
    if (point.w == RenderGuideExpansion) {
        out.color = float4(0.08, 0.40, 0.66, 0.78);
    }
    return out;
}

struct BuildGridVertex {
    float4 position [[position]];
};
vertex BuildGridVertex buildGridVertex(uint id [[vertex_id]]) {
    constexpr float2 points[] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    return {float4(points[id], 0, 1)};
}

float gridCoverage(float2 coordinate) {
    float2 width = max(fwidth(coordinate), float2(0.00001));
    float2 line = saturate(1 - abs(fract(coordinate + 0.5) - 0.5) / width);
    line *= 1 - smoothstep(float2(0.3), float2(1), width);
    return max(line.x, line.y);
}

struct BuildGridFragment {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment BuildGridFragment buildGridFragment(BuildGridVertex in [[stage_in]], constant CameraFrame &camera [[buffer(1)]],
                                             constant float4 *plane [[buffer(8)]]) {
    float2 screen = float2(in.position.x * 2 / camera.viewport.x - 1, 1 - in.position.y * 2 / camera.viewport.y);
    float3 offset = camera.right.xyz * screen.x / camera.projection.x + camera.up.xyz * screen.y / camera.projection.y;
    float3 origin = (camera.flags & RenderOrthographicProjection) != 0 ? offset : float3(0);
    float3 direction = (camera.flags & RenderOrthographicProjection) != 0 ? camera.forward.xyz : camera.forward.xyz + offset;
    if (abs(direction.y) < 0.000001) {
        discard_fragment();
    }
    float distance = (plane[0].y - origin.y) / direction.y;
    if (distance <= 0.05) {
        discard_fragment();
    }
    float3 point = origin + direction * distance;
    if (any(point.xz < plane[0].xz) || any(point.xz > plane[1].xz)) {
        discard_fragment();
    }
    float4 projected = projectPoint(point, camera);
    float depth = projected.z / projected.w;
    if (depth < 0 || depth > 1) {
        discard_fragment();
    }
    float2 coordinate = point.xz + camera.gridOffset;
    float4 color = float4(0.32, 0.43, 0.48, max(gridCoverage(coordinate) * 0.4, gridCoverage(coordinate / 16) * 0.22));
    float2 axes = saturate(1 - abs(point.xz - plane[2].xy) / max(fwidth(point.xz), float2(0.00001)));
    if (axes.x > 0) {
        color = mix(color, float4(0.3, 0.65, 1, 0.95), axes.x);
    }
    if (axes.y > 0) {
        color = mix(color, float4(1, 0.3, 0.25, 0.95), axes.y);
    }
    if (color.a < 0.001) {
        discard_fragment();
    }
    return {color, depth};
}

struct VolumeSurfaceVertex {
    float4 position [[position]];
    float clipping [[clip_distance]][8];
    float3 normal [[flat]];
};
struct VolumeSurfaceFragment {
    float4 position [[position]];
    float3 normal [[flat]];
};
struct VolumeStyle {
    float4 origin;
    float4 tint;
    float opacity;
};

vertex VolumeSurfaceVertex volumeSurfaceVertex(uint id [[vertex_id]], const device float4 *points [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                               constant float4 &origin [[buffer(3)]]) {
    float4 point = points[id];
    float3 relative = point.xyz + origin.xyz;
    VolumeSurfaceVertex out;
    out.position = projectPoint(relative, camera);
    uint face = uint(clamp(point.w, 0.0, 5.0));
    out.normal = float3(0);
    out.normal[face / 2] = (face & 1) != 0 ? 1.0 : -1.0;
    out.clipping[0] = dot(relative, camera.clip.xyz) + camera.clip.w;
    out.clipping[1] = dot(relative, camera.clip2.xyz) + camera.clip2.w;
    for (uint axis = 0; axis < 3; axis++) {
        out.clipping[2 + axis * 2] = camera.isolationEnabled != 0 ? relative[axis] - camera.isolationLower[axis] : 1;
        out.clipping[3 + axis * 2] = camera.isolationEnabled != 0 ? camera.isolationUpper[axis] - relative[axis] : 1;
    }
    return out;
}

fragment float4 volumeSurfaceFragment(VolumeSurfaceFragment in [[stage_in]]) { return float4(in.normal * 0.5 + 0.5, 1); }

vertex float4 volumeScreenVertex(uint id [[vertex_id]]) {
    constexpr float2 positions[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    return float4(positions[id], 0, 1);
}

float volumeLinearDepth(float depth, constant CameraFrame &camera) {
    return (camera.flags & RenderOrthographicProjection) != 0 ? (1 - depth) / camera.projection.z : camera.projection.z / max(depth, 1e-10);
}

float3 volumeScenePoint(float depth, float2 uv, constant CameraFrame &camera) {
    float distance = volumeLinearDepth(depth, camera);
    float span = (camera.flags & RenderOrthographicProjection) != 0 ? 1 : distance;
    float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    return camera.forward.xyz * distance + camera.right.xyz * (ndc.x * span / camera.projection.x) + camera.up.xyz * (ndc.y * span / camera.projection.y);
}

fragment float4 volumeCompositeFragment(float4 position [[position]], constant CameraFrame &camera [[buffer(1)]], constant VolumeStyle &style [[buffer(2)]],
                                        texture2d<float> normals [[texture(0)]], depth2d<float> nearest [[texture(1)]], depth2d<float> scene [[texture(2)]]) {
    float2 uv = position.xy / camera.viewport.xy;
    uint2 dimensions = uint2(normals.get_width(), normals.get_height());
    uint2 pixel = min(uint2(uv * float2(dimensions)), dimensions - 1);
    float4 here = normals.read(pixel);
    if (here.a < 0.25) {
        discard_fragment();
    }
    float depth = nearest.read(pixel);
    float sceneDepth = scene.read(uint2(position.xy));
    float3 normal = here.rgb * 2 - 1;
    uint axis = abs(normal.x) > 0.5 ? 0 : abs(normal.y) > 0.5 ? 1 : 2;
    float3 surface = volumeScenePoint(depth, (float2(pixel) + 0.5) / float2(dimensions), camera);
    float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    float3 offset = camera.right.xyz * (ndc.x / camera.projection.x) + camera.up.xyz * (ndc.y / camera.projection.y);
    bool parallel = (camera.flags & RenderOrthographicProjection) != 0;
    float3 origin = parallel ? offset : float3(0);
    float3 direction = parallel ? camera.forward.xyz : camera.forward.xyz + offset;
    if (abs(direction[axis]) < 1e-8) {
        discard_fragment();
    }
    float3 point = origin + direction * ((surface[axis] - origin[axis]) / direction[axis]);
    bool visible = sceneDepth <= 0 || dot(point, camera.forward.xyz) <= volumeLinearDepth(sceneDepth, camera) + 0.005;
    if (!visible || style.opacity <= 0) {
        discard_fragment();
    }
    float3 color = style.tint.rgb;
    if (style.opacity > 0.05) {
        float3 local = point - style.origin.xyz;
        float2 coordinate = axis == 0 ? local.yz : axis == 1 ? local.xz : local.xy;
        float2 width = max(fwidth(coordinate), float2(0.00001));
        float2 edgeDistance = min(fract(coordinate), 1 - fract(coordinate)) / width;
        float grid = (1 - smoothstep(0.3, 1.0, min(edgeDistance.x, edgeDistance.y))) * (1 - smoothstep(0.2, 0.45, max(width.x, width.y)));
        float shade = axis == 1 ? 1 : axis == 0 ? 0.88 : 0.78;
        color *= shade * mix(1.0, 0.6, grid);
    }
    return float4(color, style.opacity);
}

fragment float4 previewFragment(PreviewFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d_array<float> tiles [[texture(0)]],
                                texture2d<float> objects [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                                texture2d<float> portalSurface [[texture(6)]], texture2d_array<float> blendTiles [[texture(7)]],
                                const device uint4 *animation [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]]) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    if (in.erase == RenderPreviewHidden) {
        discard_fragment();
    }
    bool singleSided = (in.surfaceFlags & RenderSurfaceSingleSided) != 0;
    if (singleSided && !frontFacing) {
        discard_fragment();
    }
    float4 color;
    bool portal = false;
    bool unlit = false;
    if (in.layer < 0) {
        color = objects.sample(pixelSampler, in.uv);
    } else {
        uint4 frames = animation[in.layer];
        unlit = (frames.w & RenderTextureKindMask) != 0;
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        color = portal ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                       : animatedTile(tiles, blendTiles, animation, frames, in.uv, in.surfaceFlags);
    }
    color.a *= in.color.a;
    if (color.a < RenderSurfaceAlphaCutoff(in.surfaceFlags)) {
        discard_fragment();
    }
    if (!unlit) {
        color.rgb *= in.color.rgb;
    }
    color.a = RenderSurfaceOpacity(color.a, in.surfaceFlags);
    if (in.erase == RenderPreviewRemoved) {
        color.rgb = mix(color.rgb, float3(1, 0.05, 0.02), 0.7);
        color.a = 1;
    } else if (in.erase == RenderPreviewCommitted) {
        color.rgb = foggedSurfaceColor(color.rgb, in.position, camera, in.surfaceFlags);
    }
    return color;
}

typedef RenderAtmosphereUniforms AtmosphereFrame;
struct SkyVertex {
    float4 position [[position]];
    float3 direction;
};
float3 skyLinear(float3 color) { return pow(max(color, float3(0)), float3(2.2)); }
float3 skyRotate(float3 point, float angle) {
    float c = cos(angle), s = sin(angle);
    return float3(point.x * c - point.y * s, point.x * s + point.y * c, point.z);
}
float4 skyProject(float3 point, constant CameraFrame &camera) {
    float4 projected = projectPoint(point, camera);
    projected.z = 0;
    return projected;
}

vertex SkyVertex skyVertex(uint id [[vertex_id]], constant CameraFrame &camera [[buffer(1)]]) {
    constexpr float2 triangle[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    float2 point = triangle[id];
    SkyVertex out;
    out.position = float4(point, 0, 1);
    out.direction = camera.forward.xyz + camera.right.xyz * point.x / camera.projection.x + camera.up.xyz * point.y / camera.projection.y;
    return out;
}

fragment float4 skyFragment(SkyVertex in [[stage_in]], constant AtmosphereFrame &sky [[buffer(6)]], texture2d<float> endSky [[texture(3)]]) {
    float3 direction = normalize(in.direction);
    uint kind = sky.skyKind;
    if (kind == 1 || kind == 3) {
        return float4(skyLinear(sky.horizon.rgb), 1);
    }
    if (kind == 2) {
        float3 a = abs(direction);
        float2 uv = a.x > a.y && a.x > a.z ? direction.zy / a.x : a.y > a.z ? direction.xz / a.y : direction.xy / a.z;
        constexpr sampler repeatSampler(coord::normalized, address::repeat, filter::nearest);
        return float4(endSky.sample(repeatSampler, uv * 8).rgb * skyLinear(float3(40.0 / 255.0)), 1);
    }
    float horizon = 1.0 - smoothstep(-0.12, 0.2, direction.y);
    float3 color = mix(sky.sky.rgb, sky.horizon.rgb, horizon * 0.85);
    float3 sun = skyRotate(float3(0, 1, 0), sky.celestial.x);
    float glow = pow(max(0.0, 1.0 - abs(direction.y) * 2.5), 3.0) * max(0.0, dot(normalize(float3(sun.x, 0.001, sun.z)), direction));
    color = mix(color, sky.sunrise.rgb, saturate(glow * sky.sunrise.a) * (1 - sky.weather.x));
    return float4(skyLinear(color), 1);
}

struct StarVertex {
    float4 position [[position]];
};
vertex StarVertex starVertex(uint id [[vertex_id]], const device float4 *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                             constant AtmosphereFrame &sky [[buffer(6)]]) {
    StarVertex out;
    out.position = skyProject(skyRotate(vertices[id].xyz, sky.celestial.z), camera);
    return out;
}
fragment float4 starFragment(StarVertex in [[stage_in]], constant AtmosphereFrame &sky [[buffer(6)]]) { return float4(1, 1, 1, sky.celestial.w); }

struct CelestialVertex {
    float4 position [[position]];
    float2 uv;
    uint kind [[flat]];
};
vertex CelestialVertex celestialVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant CameraFrame &camera [[buffer(1)]],
                                       constant AtmosphereFrame &sky [[buffer(6)]]) {
    constexpr uint triangle[6] = {0, 1, 2, 0, 2, 3};
    constexpr float2 corners[4] = {float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 1)};
    float2 uv = corners[triangle[id]];
    float size = instance == 0 ? 30 : 20;
    float3 point = float3((uv.x * 2 - 1) * size, 100, (uv.y * 2 - 1) * size);
    CelestialVertex out;
    out.position = skyProject(skyRotate(point, instance == 0 ? sky.celestial.x : sky.celestial.y), camera);
    out.uv = float2(uv.x, 1 - uv.y);
    out.kind = instance;
    return out;
}
fragment float4 celestialFragment(CelestialVertex in [[stage_in]], constant AtmosphereFrame &sky [[buffer(6)]], texture2d<float> sun [[texture(3)]],
                                  texture2d<float> moon [[texture(4)]]) {
    constexpr sampler pixelSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
    float4 color = in.kind == 0 ? sun.sample(pixelSampler, in.uv) : moon.sample(pixelSampler, in.uv);
    return float4(color.rgb, color.a * (1 - sky.weather.x));
}

struct CloudVertex {
    float4 position [[position]];
    float4 color;
};
vertex CloudVertex cloudVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant CameraFrame &camera [[buffer(1)]],
                               constant AtmosphereFrame &sky [[buffer(6)]], texture2d<uint> cells [[texture(0)]], texture2d<float> colors [[texture(1)]]) {
    constexpr uint triangle[6] = {0, 1, 2, 0, 2, 3};
    constexpr float2 corners[4] = {float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 1)};
    uint face = id / 6;
    float2 uv = corners[triangle[id % 6]];
    int radius = int(sky.cloudGrid.z), width = radius * 2 + 1;
    int2 cell = int2(int(instance) % width - radius, int(instance) / width - radius);
    int2 dimensions = int2(cells.get_width(), cells.get_height());
    int2 coordinate = ((cell + int2(sky.cloudGrid.xy)) % dimensions + dimensions) % dimensions;
    uint flags = cells.read(uint2(coordinate)).r;
    bool active = (flags & 1) != 0 && (face == 2 || face == 3 || (flags & (face < 2 ? 2u << face : 8u << (face - 4))) != 0);
    float3 point;
    switch (face) {
        case 0:
            point = float3(0, uv.y, uv.x);
            break;
        case 1:
            point = float3(1, uv.y, 1 - uv.x);
            break;
        case 2:
            point = float3(uv.x, 0, uv.y);
            break;
        case 3:
            point = float3(uv.x, 1, 1 - uv.y);
            break;
        case 4:
            point = float3(1 - uv.x, uv.y, 0);
            break;
        default:
            point = float3(uv.x, uv.y, 1);
            break;
    }
    float3 relative = float3((float(cell.x) + point.x) * 12, point.y * 4, (float(cell.y) + point.z) * 12) + sky.cloudOrigin.xyz;
    CloudVertex out;
    out.position = active ? projectPoint(relative, camera) : float4(0, 0, -1, 1);
    float shade = face == 2 ? 0.7 : face == 3 ? 1.0 : face < 2 ? 0.9 : 0.8;
    float fade = 1 - smoothstep(512.0, 768.0, length(relative.xz));
    out.color = float4(skyLinear(sky.cloudColor.rgb) * colors.read(uint2(coordinate)).rgb * shade, sky.cloudColor.a * fade);
    return out;
}
fragment float4 cloudFragment(CloudVertex in [[stage_in]]) {
    if (in.color.a <= 0.001) {
        discard_fragment();
    }
    return in.color;
}

struct WeatherVertex {
    float4 position [[position]];
    float2 uv;
    float4 color;
    uint snow [[flat]];
};
typedef RenderWeatherColumn WeatherColumn;
vertex WeatherVertex weatherVertex(uint id [[vertex_id]], uint instance [[instance_id]], const device WeatherColumn *columns [[buffer(0)]],
                                   constant CameraFrame &camera [[buffer(1)]], constant float4 &origin [[buffer(2)]], constant float4 *lightmap [[buffer(5)]],
                                   constant AtmosphereFrame &sky [[buffer(6)]]) {
    constexpr uint triangle[6] = {0, 1, 2, 0, 2, 3};
    constexpr float2 corners[4] = {float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 1)};
    float2 uv = corners[triangle[id]];
    WeatherColumn column = columns[instance];
    float2 center = float2(column.cell & 15, column.cell >> 4) + origin.xz + 0.5;
    float distance = length(center), radius = sky.weather.w;
    float2 right = distance > 0.001 ? float2(center.y, -center.x) / distance : float2(1, 0);
    float lower = max(column.height, floor(sky.camera.y) - radius), upper = max(column.height, floor(sky.camera.y) + radius);
    float height = mix(lower, upper, uv.y);
    float3 point = float3(center.x + right.x * (uv.x - 0.5), height - sky.camera.y, center.y + right.y * (uv.x - 0.5));
    uint x = uint(int(floor(center.x + sky.camera.x))), z = uint(int(floor(center.y + sky.camera.z)));
    uint seed = x * x * 3121u + x * 45238971u ^ z * z * 418711u + z * 13761u;
    float random = float(seed & 65535) / 65535.0;
    float altitude = max(column.height, floor(sky.camera.y));
    bool snow = column.temperature - (altitude > 80 ? (altitude + column.altitudeNoise - 80) * 0.00125 : 0) < 0.15;
    WeatherVertex out;
    out.position = distance <= radius && lower < upper ? projectPoint(point, camera) : float4(0, 0, -1, 1);
    float time = sky.weather.y;
    out.uv = float2(uv.x + (snow ? sin(time * 0.1 + random * 30) * 0.25 : 0), height / 4 + random * 32 + time * (snow ? 0.12 : 1.875 + random * 0.625));
    out.color = float4(lightmap[240].rgb, saturate(1 - distance * distance / (radius * radius)) * sky.weather.x * (snow ? 0.8 : 0.5));
    out.snow = snow ? 1 : 0;
    return out;
}
fragment float4 weatherFragment(WeatherVertex in [[stage_in]], texture2d<float> rain [[texture(3)]], texture2d<float> snow [[texture(4)]]) {
    constexpr sampler rainSampler(coord::normalized, address::repeat, filter::nearest);
    float4 color = in.snow != 0 ? snow.sample(rainSampler, in.uv) : rain.sample(rainSampler, in.uv);
    color *= in.color;
    if (color.a < 0.01) {
        discard_fragment();
    }
    return color;
}

typedef RenderEffectUniforms EffectUniforms;
struct EffectVertex {
    float4 position [[position]];
    float clipping [[clip_distance]][8];
    float2 uv;
    float4 color;
    uint kind [[flat]];
};
struct EffectFragment {
    float4 position [[position]];
    float2 uv;
    float4 color;
    uint kind [[flat]];
};

vertex EffectVertex effectVertex(uint id [[vertex_id]], uint instance [[instance_id]], const device EffectUniforms *effects [[buffer(0)]],
                                 constant CameraFrame &camera [[buffer(1)]], constant float &time [[buffer(2)]]) {
    constexpr uint triangle[6] = {0, 1, 2, 0, 2, 3};
    constexpr float2 corners[4] = {float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, 1)};
    EffectUniforms effect = effects[instance / RenderEffectParticles];
    uint particle = instance % RenderEffectParticles, kind = effect.kind;
    float seed = fract(float(particle) * 0.61803399);
    float phase = fract(seed + time * 0.35), radius = effect.position.w;
    float2 uv = corners[triangle[id]];
    float3 point = effect.position.xyz;
    float4 color = float4(effect.color.rgb, 0.65);
    if (kind == 1) {
        RenderPoint first = RenderEffectPosition(kind, particle % RenderLightningSegments, radius, time),
                    next = RenderEffectPosition(kind, particle % RenderLightningSegments + 1, radius, time);
        float3 a = float3(first.x, first.y, first.z), b = float3(next.x, next.y, next.z);
        float3 side = cross(b - a, camera.forward.xyz);
        float length = max(0.001, sqrt(dot(side, side)));
        point += mix(a, b, (uv.y + 1) * 0.5) + side / length * uv.x * 0.055;
        color = float4(0.72, 0.8, 1, particle < RenderLightningSegments ? 0.95 : 0);
    } else {
        RenderPoint offset = RenderEffectPosition(kind, particle, radius, time);
        point += float3(offset.x, offset.y, offset.z);
        if (kind == 0) {
            color.a *= 0.35 + 0.65 * sin(phase * 3.14159265);
        } else {
            color = float4(1, 0.7 + seed * 0.3, 0.25, 1 - phase);
        }
        point += (camera.right.xyz * uv.x + camera.up.xyz * uv.y) * (kind == 0 ? 0.07 : 0.04);
    }
    EffectVertex out;
    out.position = projectPoint(point, camera);
    out.uv = uv;
    out.color = color;
    out.kind = kind;
    out.clipping[0] = dot(point, camera.clip.xyz) + camera.clip.w;
    out.clipping[1] = dot(point, camera.clip2.xyz) + camera.clip2.w;
    for (uint axis = 0; axis < 3; axis++) {
        out.clipping[2 + axis * 2] = camera.isolationEnabled != 0 ? point[axis] - camera.isolationLower[axis] : 1;
        out.clipping[3 + axis * 2] = camera.isolationEnabled != 0 ? camera.isolationUpper[axis] - point[axis] : 1;
    }
    return out;
}

fragment float4 effectFragment(EffectFragment in [[stage_in]]) {
    if (in.color.a <= 0.001 || in.kind != 1 && abs(in.uv.x) + abs(in.uv.y) > 1.6) {
        discard_fragment();
    }
    return in.color;
}
