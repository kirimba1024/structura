#include <metal_stdlib>
using namespace metal;

struct Quad { uint position; uint surface; uint tint; uint shape; };
struct ModelQuad { float4 positions[4]; float2 uvs[4]; };
struct CameraFrame { float4 right; float4 up; float4 forward; float4 projection; };
struct RasterVertex {
    float4 position [[position]];
    float2 uv;
    float4 tint;
    uint layer [[flat]];
    uint kind [[flat]];
};

vertex RasterVertex terrainVertex(uint vertexID [[vertex_id]],
    const device Quad *quads [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
    constant float4 &origin [[buffer(2)]], const device ModelQuad *models [[buffer(3)]]) {
    uint instance = vertexID / 6;
    vertexID %= 6;
    constexpr uint triangle[6] = {0,1,2,0,2,3};
    constexpr float2 corners[4] = {float2(0,0),float2(1,0),float2(1,1),float2(0,1)};
    Quad quad = quads[instance];
    uint vertexIndex = (quad.surface & (1 << 22)) != 0 ? 5-vertexID : vertexID;
    float2 uv = corners[triangle[vertexIndex]];
    uint face = (quad.surface >> 16) & 7;
    float3 point;
    switch (face) {
        case 0: point = float3(0,uv.y,uv.x); break;
        case 1: point = float3(1,uv.y,1-uv.x); break;
        case 2: point = float3(uv.x,0,uv.y); break;
        case 3: point = float3(uv.x,1,1-uv.y); break;
        case 4: point = float3(1-uv.x,uv.y,0); break;
        case 5: point = float3(uv.x,uv.y,1); break;
        case 6: point = float3(uv.x,uv.y,uv.x); break;
        default: point = float3(1-uv.x,uv.y,uv.x); break;
    }
    float shade = face == 3 ? 1.0 : face == 2 ? 0.55 : face < 2 ? 0.75 : face < 6 ? 0.86 : 1.0;
    uv.y = 1-uv.y;
    if ((quad.shape & 0x80000000) != 0) {
        float u = float((quad.shape & 15)+1), v = float(((quad.shape >> 4) & 15)+1);
        point *= face < 2 ? float3(1,v,u) : face < 4 ? float3(u,1,v) : float3(u,v,1);
        uv *= float2(u,v);
        if ((quad.shape & 256) != 0) { point.y *= 0.875; }
    } else if (quad.shape >= 2) {
        uint corner = triangle[vertexIndex];
        float4 modelPoint = models[quad.shape-2].positions[corner];
        point = modelPoint.xyz;
        shade = modelPoint.w;
        uv = models[quad.shape-2].uvs[corner];
    }
    if (quad.shape == 1) { point.y *= 0.875; }
    float3 block = float3(quad.position & 255, int((quad.position >> 8) & 65535)-2048, quad.position >> 24);
    float3 relative = block + point + origin.xyz;
    RasterVertex out;
    out.position = float4(dot(relative,camera.right.xyz)*camera.projection.x,
                          dot(relative,camera.up.xyz)*camera.projection.y,
                          camera.projection.z, dot(relative,camera.forward.xyz));
    out.uv = uv;
    out.layer = quad.surface & 65535;
    out.kind = ((quad.surface >> 19) & 3) | ((quad.surface >> 19) & 4);
    out.tint = float4(quad.tint & 255,(quad.tint >> 8) & 255,(quad.tint >> 16) & 255,255) / 255.0;
    out.tint.rgb *= shade;
    return out;
}

fragment float4 terrainFragment(RasterVertex in [[stage_in]], texture2d_array<float> tiles [[texture(0)]]) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    float4 color = in.kind >= 4 ? tiles.sample(pixelSampler,in.uv,in.layer,level(4.0)) : tiles.sample(pixelSampler,in.uv,in.layer);
    if (color.a < 0.5 && in.kind != 2 && in.kind < 4) { discard_fragment(); }
    color.rgb *= in.tint.rgb;
    color.a = in.kind == 2 ? min(color.a,0.62) : 1.0;
    return color;
}

struct ObjectQuad { ModelQuad geometry; uint4 material; };

vertex RasterVertex objectVertex(uint vertexID [[vertex_id]],
    const device ObjectQuad *quads [[buffer(0)]], constant CameraFrame &camera [[buffer(1)]],
    constant float4 &origin [[buffer(2)]]) {
    uint instance = vertexID / 6;
    vertexID %= 6;
    constexpr uint triangle[6] = {0,1,2,0,2,3};
    ObjectQuad quad = quads[instance];
    uint index = triangle[vertexID], tint = quad.material.x;
    float4 point = quad.geometry.positions[index];
    float3 relative = point.xyz + origin.xyz;
    RasterVertex out;
    out.position = float4(dot(relative,camera.right.xyz)*camera.projection.x,
                          dot(relative,camera.up.xyz)*camera.projection.y,
                          camera.projection.z,dot(relative,camera.forward.xyz));
    out.uv = quad.geometry.uvs[index];
    out.layer = 0; out.kind = 1;
    out.tint = float4(tint & 255,(tint >> 8) & 255,(tint >> 16) & 255,255)/255.0;
    out.tint.rgb *= point.w;
    return out;
}

fragment float4 objectFragment(RasterVertex in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler pixelSampler(coord::normalized,address::clamp_to_edge,filter::nearest);
    float4 color = atlas.sample(pixelSampler,in.uv);
    if (color.a < 0.5) { discard_fragment(); }
    return float4(color.rgb*in.tint.rgb,1);
}

struct SelectionUniforms { float4 lower; float4 upper; float4 color; };
struct SelectionVertex { float4 position [[position]]; float4 color; };

vertex SelectionVertex selectionVertex(uint id [[vertex_id]],constant SelectionUniforms &box [[buffer(0)]],
    constant CameraFrame &camera [[buffer(1)]]) {
    constexpr uint edges[24] = {0,1,0,2,0,4,1,3,1,5,2,3,2,6,3,7,4,5,4,6,5,7,6,7};
    constexpr uint faces[36] = {0,2,3,0,3,1,4,5,7,4,7,6,0,4,6,0,6,2,1,3,7,1,7,5,0,1,5,0,5,4,2,6,7,2,7,3};
    uint corner = box.lower.w > 0 ? faces[id] : edges[id];
    float3 point = mix(box.lower.xyz,box.upper.xyz,float3(corner & 1,(corner >> 1) & 1,(corner >> 2) & 1));
    SelectionVertex out;
    out.position = float4(dot(point,camera.right.xyz)*camera.projection.x,dot(point,camera.up.xyz)*camera.projection.y,
        camera.projection.z,dot(point,camera.forward.xyz));
    out.color = box.color;
    return out;
}

fragment float4 selectionFragment(SelectionVertex in [[stage_in]]) { return in.color; }
