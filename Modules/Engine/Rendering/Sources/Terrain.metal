#include <metal_stdlib>
#include "../../RenderStyle/include/RenderStyle.h"
using namespace metal;

constant bool terrainClipping [[function_constant(0)]];
constant bool terrainMasking [[function_constant(1)]];
constant bool terrainGrid [[function_constant(2)]];
constant bool orderedGeometry [[function_constant(3)]];
constant bool usesClipping = !is_function_constant_defined(terrainClipping) || terrainClipping;
constant bool usesMasking = !is_function_constant_defined(terrainMasking) || terrainMasking;
constant bool usesGrid = !is_function_constant_defined(terrainGrid) || terrainGrid;
constant bool usesOrder = is_function_constant_defined(orderedGeometry) && orderedGeometry;

typedef RenderTerrainQuad Quad;
typedef RenderModelQuad ModelQuad;
typedef RenderPartTransform PartMotion;
typedef RenderCameraFrame CameraFrame;
float4 projectPoint(float3 relative, constant CameraFrame &camera) {
    float depth = dot(relative, camera.forward.xyz);
    float2 screen = float2(dot(relative, camera.right.xyz) * camera.projection.x, dot(relative, camera.up.xyz) * camera.projection.y);
    return (camera.flags & RenderOrthographicProjection) != 0 ? float4(screen, 1 - depth * camera.projection.z, 1) : float4(screen, camera.projection.z, depth);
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
    float2 uv = corners[corner];
    uint face = (quad.surface >> RenderTerrainFaceShift) & RenderTerrainFaceMask;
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
        if (face < 2 || face > 3) {
            uv.y = 1 - point.y;
        }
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
    float3 block = float3(RenderPositionX(quad.position), RenderPositionY(quad.position), RenderPositionZ(quad.position));
    float3 relative = block + point + origin.xyz;
    if (origin.w != 0) {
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
    out.tintFog = float4(float3(quad.tint & 255, (quad.tint >> 8) & 255, (quad.tint >> 16) & 255) / 255.0,
                         camera.fog.w > 0 ? max(0.0, length(relative) - camera.fogStart) * camera.fog.w : 0);
    uint shading = camera.flags;
    float ambient = (shading & RenderDisableAmbientOcclusion) != 0
                        ? 1.0
                        : 1.0 - float((quad.surface >> (RenderAmbientShift + corner * RenderAmbientBits)) & RenderAmbientMask) * RenderAmbientStep;
    float3 light = (shading & RenderSavedLighting) != 0 && (quad.surface & RenderTerrainSavedLight) != 0
                       ? lightmap[RenderCornerLight(quad.light, corner)].rgb
                       : float3(RenderFallbackLight(shading, camera.daylightLevel));
    if (clipped && (shading & RenderSavedLighting) != 0 && (quad.surface & RenderTerrainSavedLight) != 0) {
        light = sampledFaceLight(quad.light, lightUV, lightmap);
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

fragment float4 terrainFragment(RasterFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d_array<float> tiles [[texture(0)]],
                                texture2d<float> portalSky [[texture(5)]], texture2d<float> portalSurface [[texture(6)]],
                                const device uint4 *animation [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]], const device int4 *mask [[buffer(2)]],
                                constant uint &maskSize [[buffer(3)]], constant int4 *maskOffsets [[buffer(4)]]) {
    if (usesMasking && all(abs(in.maskPoint) < 1e10) && previewReplaces(in.maskPoint, mask, maskSize, maskOffsets)) {
        discard_fragment();
    }
    constexpr sampler mipSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    uint surface = RenderSurfaceFlagsForTerrain((in.material >> 16) & 7u);
    if ((surface & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    bool mipmapped = (surface & RenderSurfaceMipmap) != 0;
    uint4 frames = animation[in.material & 65535];
    bool portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
    float4 color = portal      ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                   : mipmapped ? tiles.sample(mipSampler, in.uv, frames.x)
                               : tiles.sample(pixelSampler, in.uv, frames.x);
    if (!portal && frames.z != 0) {
        float4 next = mipmapped ? tiles.sample(mipSampler, in.uv, frames.y) : tiles.sample(pixelSampler, in.uv, frames.y);
        color = mix(color, next, as_type<float>(frames.z));
    }
    if (color.a < RenderSurfaceAlphaCutoff(surface)) {
        discard_fragment();
    }
    if (frames.w == 0) {
        color.rgb *= in.tintFog.rgb;
    }
    if (usesGrid && (camera.flags & RenderShowSurfaceGrid) != 0) {
        float2 cell = fract(in.gridCoordinate / 16.0) * 16.0;
        float2 edge = min(cell, 16.0 - cell) / max(fwidth(in.gridCoordinate), float2(0.0001));
        color.rgb *= 1.0 - 0.3 * (1.0 - smoothstep(0.0, 1.0, min(edge.x, edge.y)));
    }
    if (camera.fog.w > 0) {
        color.rgb = mix(color.rgb, camera.fog.rgb, saturate(in.tintFog.w));
    }
    color.a = RenderSurfaceOpacity(color.a, surface);
    return color;
}

typedef RenderObjectQuad ObjectQuad;

float3 animatedEntityPoint(float3 point, uint index, const device PartMotion *motions, constant CameraFrame &camera) {
    if (index == 0 || (camera.flags & RenderEntityAnimation) == 0) {
        return point;
    }
    PartMotion motion = motions[index - 1];
    return RenderEntityMotionPoint(float4(point, 1), motion).xyz;
}

float3 hurtOverlay(float3 color, float opacity) {
    if (opacity <= 0) {
        return color;
    }
    float3 value = clamp(color, 0.0, 1.0);
    float3 encoded = select(value * 12.92, 1.055 * powr(value, float3(1.0 / 2.4)) - 0.055, value > 0.0031308);
    encoded = mix(encoded, float3(1.0, 0.0, 0.0), opacity);
    return select(encoded / 12.92, powr((encoded + 0.055) / 1.055, float3(2.4)), encoded > 0.04045);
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
                                 constant float4 &origin [[buffer(2)]], const device PartMotion *motions [[buffer(3)]],
                                 constant float4 &maskOffset [[buffer(4)]], constant float4 *lightmap [[buffer(5)]],
                                 const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint instance = usesOrder ? order[vertexID / 4] : vertexID / 4;
    vertexID %= 4;
    ObjectQuad quad = quads[instance];
    uint index = vertexID, tint = quad.material.x;
    float4 point = quad.geometry.positions[index];
    float3 relative = animatedEntityPoint(point.xyz, RenderObjectMotionIndex(quad.material.y), motions, camera) + origin.xyz;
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
    out.material = RenderObjectSurfaceFlags(quad.material.y, quad.material.z) |
                   ((quad.material.z & RenderObjectCreature) != 0 ? RenderObjectFragmentCreature : 0) | (quad.material.z & 0xffff0000u);
    out.opacity = RenderObjectOpacity(quad.material.z, quad.material.w);
    out.tintFog = float4(float3(tint & 255, (tint >> 8) & 255, (tint >> 16) & 255) / 255.0,
                         camera.fog.w > 0 ? max(0.0, length(relative) - camera.fogStart) * camera.fog.w : 0);
    bool emissive = (out.material & RenderSurfaceEmissive) != 0;
    out.light = emissive ? float3(1)
                : (shading & RenderSavedLighting) != 0 && (quad.material.z & RenderObjectSavedLight) != 0
                    ? lightmap[tint >> 24].rgb
                    : float3(RenderFallbackLight(shading, camera.daylightLevel));
    out.tintFog.rgb *= ((out.material & RenderSurfaceUnshaded) != 0 || (shading & RenderDisableFaceShading) != 0 ? 1.0 : point.w);
    return out;
}

fragment float4 objectFragment(ObjectFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d<float> atlas [[texture(0)]],
                               texture2d_array<float> tiles [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                               texture2d<float> portalSurface [[texture(6)]], const device uint4 *animation [[buffer(0)]],
                               constant CameraFrame &camera [[buffer(1)]], const device int4 *mask [[buffer(2)]], constant uint &maskSize [[buffer(3)]],
                               constant int4 *maskOffsets [[buffer(4)]]) {
    if ((in.material & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    if (usesMasking && all(abs(in.maskPoint) < 1e10) && previewReplaces(in.maskPoint, mask, maskSize, maskOffsets)) {
        discard_fragment();
    }
    constexpr sampler pixelSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
    constexpr sampler tileSampler(coord::normalized, address::repeat, filter::nearest);
    constexpr sampler mipSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    uint layer = in.material >> 16;
    float4 color;
    bool portal = false;
    if (layer == 0) {
        color = atlas.sample(pixelSampler, in.uv);
    } else {
        uint4 frames = animation[layer - 1];
        bool mipmapped = (in.material & RenderSurfaceMipmap) != 0;
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        color = portal      ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                : mipmapped ? tiles.sample(mipSampler, in.uv, frames.x)
                            : tiles.sample(tileSampler, in.uv, frames.x);
        if (!portal && frames.z != 0) {
            color = mix(color, mipmapped ? tiles.sample(mipSampler, in.uv, frames.y) : tiles.sample(tileSampler, in.uv, frames.y), as_type<float>(frames.z));
        }
    }
    color.a *= in.opacity;
    if (color.a < RenderSurfaceAlphaCutoff(in.material)) {
        discard_fragment();
    }
    if (!portal) {
        color.rgb *= in.tintFog.rgb;
    }
    if ((in.material & RenderObjectFragmentCreature) != 0 && (in.material & RenderSurfaceNoOverlay) == 0) {
        color.rgb = hurtOverlay(color.rgb, camera.modelReaction.y);
    }
    color.rgb *= in.light;
    if (camera.fog.w > 0) {
        color.rgb =
            (in.material & RenderSurfaceFadeFog) != 0 ? color.rgb * (1 - saturate(in.tintFog.w)) : mix(color.rgb, camera.fog.rgb, saturate(in.tintFog.w));
    }
    return float4(color.rgb, RenderSurfaceOpacity(color.a, in.material));
}

typedef RenderSelectionUniforms SelectionUniforms;
struct SelectionVertex {
    float4 position [[position]];
    float4 color;
    float dashed [[flat]];
};

vertex SelectionVertex selectionVertex(uint id [[vertex_id]], constant SelectionUniforms &box [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]]) {
    constexpr uint edges[24] = {0, 1, 0, 2, 0, 4, 1, 3, 1, 5, 2, 3, 2, 6, 3, 7, 4, 5, 4, 6, 5, 7, 6, 7};
    constexpr uint faces[36] = {0, 2, 3, 0, 3, 1, 4, 5, 7, 4, 7, 6, 0, 4, 6, 0, 6, 2, 1, 3, 7, 1, 7, 5, 0, 1, 5, 0, 5, 4, 2, 6, 7, 2, 7, 3};
    uint corner = box.filled != 0 ? faces[id] : edges[id];
    float3 point = mix(box.lower.xyz, box.upper.xyz, float3(corner & 1, (corner >> 1) & 1, (corner >> 2) & 1));
    SelectionVertex out;
    out.position = projectPoint(point, camera);
    out.color = box.color;
    out.dashed = box.filled == 0 ? float(box.dashed) : 0;
    return out;
}

fragment float4 selectionFragment(SelectionVertex in [[stage_in]]) {
    if (in.dashed > 0 && fmod(in.position.x + in.position.y, 14.0) > 8.0) {
        discard_fragment();
    }
    return in.color;
}

SelectionVertex edgeRibbon(float3 a, float3 b, uint corner, float4 color, float dashed, float width, constant CameraFrame &camera) {
    SelectionVertex out;
    float da = dot(a, camera.forward.xyz), db = dot(b, camera.forward.xyz);
    if ((camera.flags & RenderOrthographicProjection) == 0) {
        if (da < 0.101 && db < 0.101) {
            out.position = float4(0, 0, -1, 1);
            out.color = color;
            out.dashed = dashed;
            return out;
        }
        if (da < 0.101) {
            a = mix(a, b, (0.101 - da) / (db - da));
        } else if (db < 0.101) {
            b = mix(b, a, (0.101 - db) / (da - db));
        }
    }
    float4 p = projectPoint(a, camera), q = projectPoint(b, camera);
    float2 delta = (q.xy / q.w - p.xy / p.w) * camera.viewport.xy;
    float length = max(0.001, metal::length(delta));
    float2 normal = float2(-delta.y, delta.x) / length * width / max(camera.viewport.xy, float2(1));
    constexpr uint endpoints[6] = {0, 1, 1, 0, 1, 0};
    constexpr float sides[6] = {-1, -1, 1, -1, 1, 1};
    out.position = endpoints[corner] == 0 ? p : q;
    out.position.xy += normal * sides[corner] * out.position.w;
    out.position.z += 0.000002 * out.position.w;
    out.color = color;
    out.dashed = dashed;
    return out;
}

vertex SelectionVertex outlineVertex(uint id [[vertex_id]], constant SelectionUniforms &box [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                     constant float &width [[buffer(4)]]) {
    constexpr uint edges[24] = {0, 1, 0, 2, 0, 4, 1, 3, 1, 5, 2, 3, 2, 6, 3, 7, 4, 5, 4, 6, 5, 7, 6, 7};
    uint a = edges[(id / 6) * 2], b = edges[(id / 6) * 2 + 1];
    float3 lo = box.lower.xyz - 0.003, hi = box.upper.xyz + 0.003;
    float3 first = mix(lo, hi, float3(a & 1, (a >> 1) & 1, (a >> 2) & 1));
    float3 second = mix(lo, hi, float3(b & 1, (b >> 1) & 1, (b >> 2) & 1));
    return edgeRibbon(first, second, id % 6, box.color, float(box.dashed), width, camera);
}

vertex SelectionVertex brushOutlineVertex(uint id [[vertex_id]], const device float4 *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                          constant float4 &color [[buffer(2)]], constant float4 &origin [[buffer(3)]], constant float &width [[buffer(4)]]) {
    float3 a = vertices[(id / 6) * 2].xyz + origin.xyz, b = vertices[(id / 6) * 2 + 1].xyz + origin.xyz;
    float3 lift = -camera.forward.xyz * 0.004;
    return edgeRibbon(a + lift, b + lift, id % 6, color, 0, width, camera);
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
    return edgeRibbon(center + first * radius, center + second * radius, id % 6, color, 0, width, camera);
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

PreviewOutput previewOutput(PreviewInput input, constant CameraFrame &camera, constant float4 &origin, const device PartMotion *motions, float3 light) {
    float3 point = input.position.xyz;
    uint motionIndex = RenderPreviewMotion(uint(input.texture.w));
    point = animatedEntityPoint(point, motionIndex, motions, camera);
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
    out.surfaceFlags = RenderPreviewSurfaceFlags(uint(input.position.w));
    out.uv = input.texture.xy;
    out.layer = int(input.texture.z);
    out.erase = RenderPreviewMode(uint(input.texture.w));
    out.color = input.color;
    if (camera.acceptedPreview > 0) {
        out.erase = out.erase == RenderPreviewRemoved ? RenderPreviewHidden : RenderPreviewCommitted;
    }
    if ((out.surfaceFlags & RenderSurfaceEmissive) == 0) {
        out.color.rgb *= light;
    }
    return out;
}

vertex PreviewOutput previewVertex(uint id [[vertex_id]], const device PreviewInput *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                   constant float4 &origin [[buffer(2)]], const device PartMotion *motions [[buffer(3)]],
                                   const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint source = usesOrder ? order[id / RenderPreviewVertexCount] * RenderPreviewVertexCount + id % RenderPreviewVertexCount : id;
    return previewOutput(vertices[source], camera, origin, motions, float3(RenderFallbackLight(camera.flags, camera.daylightLevel)));
}

vertex PreviewOutput worldPreviewVertex(uint id [[vertex_id]], const device PreviewInput *vertices [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                        constant float4 &origin [[buffer(2)]], const device PartMotion *motions [[buffer(3)]],
                                        constant float4 *lightmap [[buffer(5)]], const device uint *order [[buffer(6), function_constant(usesOrder)]]) {
    uint source = usesOrder ? order[id / RenderPreviewVertexCount] * RenderPreviewVertexCount + id % RenderPreviewVertexCount : id;
    PreviewInput input = vertices[source];
    uint flags = uint(input.position.w);
    float3 light = float3(RenderFallbackLight(camera.flags, camera.daylightLevel));
    if ((camera.flags & RenderSavedLighting) != 0 && RenderPreviewHasLight(flags) != 0 && (flags & RenderSurfaceEmissive) == 0) {
        if (RenderPreviewInterpolatesLight(flags) != 0) {
            const device PreviewInput *face = vertices + RenderPreviewFaceBase(source);
            uint corners = RenderPreviewCornerLights(uint(face[0].texture.w), uint(face[1].texture.w), uint(face[2].texture.w), uint(face[3].texture.w));
            light = sampledFaceLight(corners, RenderPreviewClippedLightUV(input.texture.xy), lightmap);
        } else {
            light = lightmap[RenderPreviewLightSample(uint(input.texture.w))].rgb;
        }
    }
    return previewOutput(input, camera, origin, motions, light);
}

fragment float4 modelFragment(PreviewFragment in [[stage_in]], bool frontFacing [[front_facing]], constant CameraFrame &camera [[buffer(1)]],
                              texture2d_array<float> tiles [[texture(0)]], texture2d<float> objects [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                              texture2d<float> portalSurface [[texture(6)]], const device uint4 *animation [[buffer(0)]]) {
    if ((in.surfaceFlags & RenderSurfaceSingleSided) != 0 && !frontFacing) {
        discard_fragment();
    }
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    constexpr sampler mipSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    float4 color;
    bool portal = false;
    if (in.layer < 0) {
        color = objects.sample(pixelSampler, in.uv);
    } else {
        uint4 frames = animation[in.layer];
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        bool mipmapped = (in.surfaceFlags & RenderSurfaceMipmap) != 0;
        color = portal      ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                : mipmapped ? tiles.sample(mipSampler, in.uv, frames.x)
                            : tiles.sample(pixelSampler, in.uv, frames.x);
        if (!portal && frames.z != 0) {
            color = mix(color, mipmapped ? tiles.sample(mipSampler, in.uv, frames.y) : tiles.sample(pixelSampler, in.uv, frames.y), as_type<float>(frames.z));
        }
    }
    color.a *= in.color.a;
    if (color.a < RenderSurfaceAlphaCutoff(in.surfaceFlags)) {
        discard_fragment();
    }
    if (!portal) {
        color.rgb *= in.color.rgb;
    }
    if ((in.surfaceFlags & RenderSurfaceNoOverlay) == 0) {
        color.rgb = hurtOverlay(color.rgb, camera.modelReaction.y);
    }
    color.a = RenderSurfaceOpacity(color.a, in.surfaceFlags);
    return color;
}

vertex SelectionVertex guideVertex(uint id [[vertex_id]], const device float4 *points [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]]) {
    float4 point = points[id];
    SelectionVertex out;
    out.position = projectPoint(point.xyz, camera);
    out.color = point.w > 0.5 ? float4(0.35, 0.72, 1.0, 0.5) : float4(1.0, 0.88, 0.3, 0.65);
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
        out.color = float4(0.18, 0.22, 0.25, 0.75);
    }
    if (point.w == RenderGuideExpansion) {
        out.color = float4(0.08, 0.40, 0.66, 0.78);
    }
    return out;
}

struct BuildGridVertex {
    float4 position [[position]];
};
struct BuildGridFragment {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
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

fragment BuildGridFragment buildGridFragment(BuildGridVertex in [[stage_in]], constant CameraFrame &camera [[buffer(1)]],
                                             constant float4 *plane [[buffer(0)]]) {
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
    uint4 size;
    float4 appearance;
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

struct VolumeFogStyle {
    float4 origin;
    uint4 size;
    float4 envelope;
    float4 aura;
    float4 cavern;
    float4 settings;
    float4 lower;
    float4 upper;
};

bool volumeRayBounds(float3 lower, float3 upper, float3 origin, float3 direction, thread float &first, thread float &last) {
    if (any(lower >= upper)) {
        return false;
    }
    for (uint axis = 0; axis < 3; axis++) {
        if (abs(direction[axis]) < 1e-8) {
            if (origin[axis] < lower[axis] || origin[axis] >= upper[axis]) {
                return false;
            }
        } else {
            float a = (lower[axis] - origin[axis]) / direction[axis];
            float b = (upper[axis] - origin[axis]) / direction[axis];
            first = max(first, min(a, b));
            last = min(last, max(a, b));
        }
    }
    return last > first;
}

bool volumeRayPlane(float4 plane, float3 origin, float3 direction, thread float &first, thread float &last) {
    float start = dot(origin, plane.xyz) + plane.w;
    float slope = dot(direction, plane.xyz);
    if (abs(slope) < 1e-8) {
        return start >= 0;
    }
    float distance = -start / slope;
    if (slope > 0) {
        first = max(first, distance);
    } else {
        last = min(last, distance);
    }
    return last > first;
}

fragment float4 volumeFogFragment(float4 position [[position]], const device uchar *cells [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
                                  constant VolumeFogStyle &style [[buffer(2)]], depth2d<float> scene [[texture(2)]]) {
    float2 uv = position.xy / camera.viewport.xy;
    float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    bool parallel = (camera.flags & RenderOrthographicProjection) != 0;
    float3 offset = camera.right.xyz * (ndc.x / camera.projection.x) + camera.up.xyz * (ndc.y / camera.projection.y);
    float3 rayOrigin = parallel ? offset : float3(0);
    float3 direction = parallel ? camera.forward.xyz : normalize(camera.forward.xyz + offset);
    float first = parallel ? 0 : camera.projection.z / max(dot(direction, camera.forward.xyz), 1e-6);
    float last = 1e20;
    float3 lower = style.origin.xyz + style.lower.xyz, upper = style.origin.xyz + style.upper.xyz;
    if (camera.isolationEnabled != 0) {
        lower = max(lower, camera.isolationLower.xyz);
        upper = min(upper, camera.isolationUpper.xyz);
    }
    if (!volumeRayBounds(lower, upper, rayOrigin, direction, first, last) || !volumeRayPlane(camera.clip, rayOrigin, direction, first, last) ||
        !volumeRayPlane(camera.clip2, rayOrigin, direction, first, last)) {
        discard_fragment();
    }
    float sceneDepth = scene.read(uint2(position.xy));
    float sceneDistance = 1e20;
    float hiddenWeight = 0;
    if (sceneDepth > 0) {
        float3 point = volumeScenePoint(sceneDepth, uv, camera);
        sceneDistance = dot(point - rayOrigin, direction);
        int3 owner = int3(floor(point + direction * 0.004 - style.origin.xyz));
        if (all(owner >= 0) && all(uint3(owner) < style.size.xyz)) {
            uint index = uint(owner.x) + uint(owner.z) * style.size.x + uint(owner.y) * style.size.x * style.size.z;
            if ((cells[index] & RenderVolumeOccupied) != 0) {
                hiddenWeight = style.settings.y;
            }
        }
        if (hiddenWeight == 0) {
            last = min(last, sceneDistance);
        }
    }
    if (last <= first) {
        discard_fragment();
    }
    float3 localOrigin = rayOrigin - style.origin.xyz;
    int3 cell = clamp(int3(floor(localOrigin + direction * (first + 0.0001))), int3(0), int3(style.size.xyz) - 1);
    int3 step = select(int3(-1), int3(1), direction >= 0);
    bool3 stationary = abs(direction) < 1e-8;
    float3 safeDirection = select(direction, float3(1), stationary);
    float3 delta = select(1 / abs(safeDirection), float3(1e20), stationary);
    float3 boundary = float3(cell) + select(float3(0), float3(1), step > 0);
    float3 next = select((boundary - localOrigin) / safeDirection, float3(1e20), stationary);
    float3 lengths = float3(0);
    float distance = first;
    for (uint iteration = 0; iteration < uint(style.settings.w); iteration++) {
        if (any(cell < 0) || any(uint3(cell) >= style.size.xyz) || distance >= last) {
            break;
        }
        float crossing = min(next.x, min(next.y, next.z));
        float end = min(crossing, last);
        float segment = max(0.0, end - distance);
        float visible = clamp(sceneDistance - distance, 0.0, segment);
        float length = visible + (segment - visible) * hiddenWeight;
        uint index = uint(cell.x) + uint(cell.z) * style.size.x + uint(cell.y) * style.size.x * style.size.z;
        uint kind = uint(cells[index]) & style.size.w;
        if ((kind & RenderVolumeEnvelope) != 0) {
            lengths.x += length;
        }
        if ((kind & RenderVolumeAura) != 0) {
            lengths.y += length;
        }
        if ((kind & RenderVolumeCavern) != 0) {
            lengths.z += length;
        }
        if (end >= last) {
            break;
        }
        bool3 crossed = next <= crossing + 0.00001;
        cell += select(int3(0), step, crossed);
        next += select(float3(0), delta, crossed);
        distance = end;
    }
    float3 coverage = 1 - exp(-lengths * float3(style.envelope.w, style.aura.w, style.cavern.w));
    float a = coverage.x * style.settings.x;
    float b = coverage.y * style.settings.x * 0.75 * (1 - coverage.x * 0.85);
    float c = coverage.z * style.settings.x * 0.55 * (1 - coverage.x * 0.85) * (1 - coverage.y * 0.6);
    float3 weights = float3(a, b * (1 - a), c * (1 - a) * (1 - b));
    float total = weights.x + weights.y + weights.z;
    if (total < 0.0001) {
        discard_fragment();
    }
    float3 color = (style.envelope.rgb * weights.x + style.aura.rgb * weights.y + style.cavern.rgb * weights.z) / total;
    return float4(color, min(style.settings.x, total));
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
    bool visible = depth >= sceneDepth - 0.000002;
    constexpr int2 offsets[4] = {int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1)};
    bool edge = false;
    for (uint i = 0; i < 4; i++) {
        uint2 neighbor = uint2(clamp(int2(pixel) + offsets[i], int2(0), int2(dimensions) - 1));
        float4 beside = normals.read(neighbor);
        edge = edge || beside.a < 0.25 || distance(here.rgb, beside.rgb) > 0.4 ||
               abs(volumeLinearDepth(depth, camera) - volumeLinearDepth(nearest.read(neighbor), camera)) > 0.55;
    }
    if (style.appearance.w < 0) {
        if (visible || !edge || fmod(position.x + position.y, 14.0) > 7) {
            discard_fragment();
        }
        return float4(style.tint.rgb, style.appearance.z);
    }
    float alpha = style.appearance.x;
    if (abs(depth - sceneDepth) < 0.000002) {
        alpha *= 0.2;
    }
    if (edge && style.appearance.y > 0) {
        alpha = style.appearance.y;
    }
    if (alpha <= 0) {
        discard_fragment();
    }
    if (!visible) {
        if (!edge || style.appearance.z <= 0 || fmod(position.x + position.y, 14.0) > 7) {
            discard_fragment();
        }
        alpha = style.appearance.z;
    }
    return float4(style.tint.rgb, alpha);
}

fragment float4 previewFragment(PreviewFragment in [[stage_in]], bool frontFacing [[front_facing]], texture2d_array<float> tiles [[texture(0)]],
                                texture2d<float> objects [[texture(1)]], texture2d<float> portalSky [[texture(5)]],
                                texture2d<float> portalSurface [[texture(6)]], const device uint4 *animation [[buffer(0)]],
                                constant CameraFrame &camera [[buffer(1)]]) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, filter::nearest);
    constexpr sampler terrainSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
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
        unlit = frames.w != 0;
        portal = frames.w == RenderPortalTexture || frames.w == RenderGatewayTexture;
        bool mipmapped = (in.surfaceFlags & RenderSurfaceMipmap) != 0;
        color = portal      ? portalColor(in.position.xy, camera, frames, portalSky, portalSurface)
                : mipmapped ? tiles.sample(terrainSampler, in.uv, frames.x)
                            : tiles.sample(pixelSampler, in.uv, frames.x);
        if (!portal && frames.z != 0) {
            color =
                mix(color, mipmapped ? tiles.sample(terrainSampler, in.uv, frames.y) : tiles.sample(pixelSampler, in.uv, frames.y), as_type<float>(frames.z));
        }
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
