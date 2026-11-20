#include <metal_stdlib>
#include "../../../Engine/RenderStyle/include/RenderStyle.h"
using namespace metal;

typedef RenderMapUniforms MapUniforms;

struct MapVertex {
    float4 position [[position]];
    float2 uv;
};

vertex MapVertex mapVertex(uint id [[vertex_id]], constant MapUniforms &u [[buffer(0)]]) {
    float2 uv = float2(id & 1, id >> 1);
    float2 p = u.rect.xy + uv * u.rect.zw;
    return {float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), uv};
}

fragment float4 mapFragment(MapVertex v [[stage_in]], constant MapUniforms &u [[buffer(0)]], texture2d<float> colors [[texture(0)]],
                            texture2d<uint> indices [[texture(1)]], texture2d<float> atlas [[texture(2)]]) {
    constexpr sampler nearest(coord::normalized, address::clamp_to_edge, filter::nearest, mip_filter::nearest);
    float2 cell = v.uv * float2(indices.get_width(), indices.get_height());
    uint tile = indices.read(uint2(cell)).r;
    if (tile == RenderMapUnknownIndex)
        return float4(float3(RenderMapUnknownShade), 1);
    float4 color;
    if (u.textured && tile && u.pixelsPerBlock >= 1) {
        uint index = tile - 1;
        float2 grid = u.atlasSize / 16;
        float2 origin = float2(index % uint(grid.x), index / uint(grid.x));
        float lod = clamp(log2(16 / u.pixelsPerBlock), 0.0f, 4.0f);
        color = atlas.sample(nearest, (origin + fract(cell)) / grid, level(lod));
    } else {
        color = colors.sample(nearest, v.uv, level(max(0.0f, log2(1 / u.pixelsPerBlock))));
    }
    return float4(mix(float3(RenderMapEmptyShade), color.rgb, color.a), 1);
}

vertex MapVertex mapImageVertex(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
    float2 uv = float2(id & 1, id >> 1);
    float2 p = rect.xy + uv * rect.zw;
    return {float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), uv};
}

fragment float4 mapImageFragment(MapVertex v [[stage_in]], texture2d<float> image [[texture(0)]]) {
    constexpr sampler linear(coord::normalized, address::clamp_to_edge, filter::linear);
    return image.sample(linear, v.uv);
}
