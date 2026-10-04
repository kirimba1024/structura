#include <metal_stdlib>
using namespace metal;

struct Quad { uint position; uint surface; uint tint; uint shape; };
struct ModelQuad { float4 positions[4]; float2 uvs[4]; };
struct CameraFrame { float4 right; float4 up; float4 forward; float4 projection; float4 clip; float4 clip2; float4 fog; };
struct RasterVertex {
    float4 position [[position]];
    float clipping [[clip_distance]] [2];
    float2 uv;
    float4 tint;
    float fogDistance;
    uint layer [[flat]];
    uint kind [[flat]];
};
struct RasterFragment {
    float4 position [[position]];
    float2 uv;
    float4 tint;
    float fogDistance;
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
    uint ao02 = ((quad.surface >> 23) & 3)+((quad.surface >> 27) & 3);
    uint ao13 = ((quad.surface >> 25) & 3)+((quad.surface >> 29) & 3);
    uint corner = (triangle[vertexIndex]+uint(ao02 < ao13)) & 3;
    float2 uv = corners[corner];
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
    if ((quad.shape & 0xc0000000) == 0x40000000) {
        uint corner = uint(point.x > 0.5)+uint(point.z > 0.5)*2;
        point.y *= float((quad.shape >> (corner*7)) & 127)/127.0;
        if (face < 2 || face > 3) { uv.y = 1-point.y; }
    } else if ((quad.shape & 0x80000000) != 0) {
        float u = float((quad.shape & 15)+1), v = float(((quad.shape >> 4) & 15)+1);
        point *= face < 2 ? float3(1,v,u) : face < 4 ? float3(u,1,v) : float3(u,v,1);
        uv *= float2(u,v);
        if ((quad.shape & 256) != 0) { point.y *= 0.875; }
        if ((quad.shape & 65536) != 0) { point.y *= float((quad.shape >> 9) & 127)/127.0; }
    } else if (quad.shape >= 2) {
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
    out.clipping[0] = dot(relative,camera.clip.xyz)+camera.clip.w;
    out.clipping[1] = dot(relative,camera.clip2.xyz)+camera.clip2.w;
    out.fogDistance = camera.fog.w > 0 ? length(relative)*camera.fog.w : 0;
    out.uv = uv;
    out.layer = quad.surface & 65535;
    out.kind = (quad.surface >> 19) & 3;
    out.tint = float4(quad.tint & 255,(quad.tint >> 8) & 255,(quad.tint >> 16) & 255,255) / 255.0;
    uint shading = uint(camera.projection.w);
    float ambient = (shading & 4) != 0 ? 1.0 : 1.0-float((quad.surface >> (23+corner*2)) & 3)*0.2;
    out.tint.rgb *= ((shading & 2) != 0 ? 1.0 : shade)*ambient;
    return out;
}

fragment float4 terrainFragment(RasterFragment in [[stage_in]], texture2d_array<float> tiles [[texture(0)]],const device uint4 *animation [[buffer(0)]],constant CameraFrame &camera [[buffer(1)]]) {
    constexpr sampler pixelSampler(coord::normalized, address::repeat, mag_filter::nearest, min_filter::nearest, mip_filter::linear);
    uint4 frames = animation[in.layer];
    float4 color = tiles.sample(pixelSampler,in.uv,frames.x);
    if (frames.z != 0) {
        float4 next = tiles.sample(pixelSampler,in.uv,frames.y);
        color = mix(color,next,as_type<float>(frames.z));
    }
    if (color.a < 0.5 && in.kind != 2) { discard_fragment(); }
    color.rgb *= in.tint.rgb;
    if (camera.fog.w > 0) { color.rgb = mix(color.rgb,camera.fog.rgb,saturate(in.fogDistance)); }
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
    uint shading = uint(camera.projection.w);
    bool hidden = (shading & 8) != 0 && quad.material.z == 1;
    out.clipping[0] = hidden ? -1.0 : dot(relative,camera.clip.xyz)+camera.clip.w;
    out.clipping[1] = hidden ? -1.0 : dot(relative,camera.clip2.xyz)+camera.clip2.w;
    out.fogDistance = camera.fog.w > 0 ? length(relative)*camera.fog.w : 0;
    out.uv = quad.geometry.uvs[index];
    out.layer = 0; out.kind = 1;
    out.tint = float4(tint & 255,(tint >> 8) & 255,(tint >> 16) & 255,255)/255.0;
    out.tint.rgb *= (shading & 2) != 0 ? 1.0 : point.w;
    return out;
}

fragment float4 objectFragment(RasterFragment in [[stage_in]], texture2d<float> atlas [[texture(0)]],constant CameraFrame &camera [[buffer(1)]]) {
    constexpr sampler pixelSampler(coord::normalized,address::clamp_to_edge,filter::nearest);
    float4 color = atlas.sample(pixelSampler,in.uv);
    if (color.a < 0.5) { discard_fragment(); }
    color.rgb *= in.tint.rgb;
    if (camera.fog.w > 0) { color.rgb = mix(color.rgb,camera.fog.rgb,saturate(in.fogDistance)); }
    return float4(color.rgb,1);
}

struct SelectionUniforms { float4 lower; float4 upper; float4 color; };
struct SelectionVertex { float4 position [[position]]; float4 color; float dashed [[flat]]; };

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
    out.dashed = box.lower.w == 0 ? box.upper.w : 0;
    return out;
}

fragment float4 selectionFragment(SelectionVertex in [[stage_in]]) {
    if (in.dashed > 0 && fmod(in.position.x+in.position.y,14.0) > 8.0) { discard_fragment(); }
    return in.color;
}

struct PreviewInput { float4 position; float4 texture; float4 color; };
struct PreviewOutput {
    float4 position [[position]];
    float clipping [[clip_distance]] [2];
    float2 uv;
    float4 color;
    int layer [[flat]];
    uint erase [[flat]];
};
struct PreviewFragment {
    float4 position [[position]];
    float2 uv;
    float4 color;
    int layer [[flat]];
    uint erase [[flat]];
};

vertex PreviewOutput previewVertex(uint id [[vertex_id]],const device PreviewInput *vertices [[buffer(0)]],
    constant CameraFrame &camera [[buffer(1)]],constant float4 &origin [[buffer(2)]]) {
    PreviewInput input = vertices[id];
    float3 relative = input.position.xyz+origin.xyz;
    PreviewOutput out;
    out.position = float4(dot(relative,camera.right.xyz)*camera.projection.x,dot(relative,camera.up.xyz)*camera.projection.y,
        camera.projection.z,dot(relative,camera.forward.xyz));
    out.clipping[0] = dot(relative,camera.clip.xyz)+camera.clip.w;
    out.clipping[1] = dot(relative,camera.clip2.xyz)+camera.clip2.w;
    out.uv = input.texture.xy; out.layer = int(input.texture.z); out.erase = uint(input.texture.w); out.color = input.color;
    return out;
}

fragment float4 modelFragment(PreviewFragment in [[stage_in]],bool frontFacing [[front_facing]],texture2d_array<float> tiles [[texture(0)]],texture2d<float> objects [[texture(1)]],const device uint4 *animation [[buffer(0)]]) {
    if (in.layer >= 0 && in.color.a >= 1.0 && !frontFacing) { discard_fragment(); }
    constexpr sampler pixelSampler(coord::normalized,address::repeat,filter::nearest);
    float4 color;
    if (in.layer < 0) { color = objects.sample(pixelSampler,in.uv); }
    else {
        uint4 frames = animation[in.layer];
        color = tiles.sample(pixelSampler,in.uv,frames.x);
        if (frames.z != 0) { color = mix(color,tiles.sample(pixelSampler,in.uv,frames.y),as_type<float>(frames.z)); }
    }
    if (color.a < (in.color.a < 1.0 ? 0.1 : 0.5)) { discard_fragment(); }
    color.rgb *= in.color.rgb;
    color.a = in.color.a < 1.0 ? min(color.a,in.color.a) : 1.0;
    return color;
}

vertex SelectionVertex guideVertex(uint id [[vertex_id]],const device float4 *points [[buffer(0)]],constant CameraFrame &camera [[buffer(1)]]) {
    float4 point = points[id];
    SelectionVertex out;
    out.position = float4(dot(point.xyz,camera.right.xyz)*camera.projection.x,dot(point.xyz,camera.up.xyz)*camera.projection.y,
        camera.projection.z,dot(point.xyz,camera.forward.xyz));
    out.color = point.w > 0.5 ? float4(0.35,0.72,1.0,0.5) : float4(1.0,0.88,0.3,0.65);
    return out;
}

vertex SelectionVertex auraVertex(uint id [[vertex_id]],const device float4 *points [[buffer(0)]],constant CameraFrame &camera [[buffer(1)]],
    constant float4 &color [[buffer(2)]],constant float4 &origin [[buffer(3)]]) {
    float3 relative = points[id].xyz+origin.xyz;
    SelectionVertex out;
    out.position = float4(dot(relative,camera.right.xyz)*camera.projection.x,dot(relative,camera.up.xyz)*camera.projection.y,
        camera.projection.z,dot(relative,camera.forward.xyz));
    out.color = color;
    return out;
}

fragment float4 previewFragment(PreviewFragment in [[stage_in]],texture2d_array<float> tiles [[texture(0)]],
    texture2d<float> objects [[texture(1)]],const device uint4 *animation [[buffer(0)]]) {
    constexpr sampler pixelSampler(coord::normalized,address::repeat,filter::nearest);
    float4 color = in.layer < 0 ? objects.sample(pixelSampler,in.uv) : tiles.sample(pixelSampler,in.uv,animation[in.layer].x);
    if (color.a < 0.1) { discard_fragment(); }
    color *= in.color;
    color.rgb = mix(color.rgb,in.erase > 0 ? float3(1,0.05,0.02) : float3(0.75,1,0.8),in.erase > 0 ? 0.7 : 0.15);
    color.a *= 0.55;
    return color;
}
