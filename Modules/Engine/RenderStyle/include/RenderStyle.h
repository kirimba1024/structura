#pragma once

#ifdef __METAL_VERSION__
#include <metal_stdlib>
typedef metal::float2 RenderFloat2;
typedef metal::float4 RenderFloat4;
typedef metal::uint4 RenderUInt4;
typedef metal::int4 RenderInt4;
#else
#include <simd/simd.h>
typedef simd_float2 RenderFloat2;
typedef simd_float4 RenderFloat4;
typedef simd_uint4 RenderUInt4;
typedef simd_int4 RenderInt4;
#endif

#ifdef __METAL_VERSION__
#define STRUCTURA_CLOSED_ENUM
#else
#define STRUCTURA_CLOSED_ENUM __attribute__((enum_extensibility(closed)))
#endif

typedef enum STRUCTURA_CLOSED_ENUM RenderMaterialKind : unsigned int {
    RenderMaterialKindOpaque = 0,
    RenderMaterialKindCutout = 1,
    RenderMaterialKindTranslucent = 2,
    RenderMaterialKindCross = 3
} RenderMaterialKind;

#undef STRUCTURA_CLOSED_ENUM

enum {
    RenderVolumeEnvelope = 1,
    RenderVolumeAura = 2,
    RenderVolumeCavern = 4,
    RenderVolumeGround = 8,
};

typedef struct {
    unsigned int position;
    unsigned int surface;
    unsigned int tint;
    unsigned int shape;
    unsigned int light;
} RenderTerrainQuad;
typedef struct {
    RenderFloat4 positions[4];
    RenderFloat2 uvs[4];
} RenderModelQuad;
typedef struct {
    RenderModelQuad geometry;
    RenderUInt4 material;
} RenderObjectQuad;
typedef struct {
    RenderFloat4 x;
    RenderFloat4 y;
    RenderFloat4 z;
} RenderPartTransform;
typedef struct {
    RenderFloat4 pointShade;
    RenderFloat2 uv;
    unsigned int style;
    unsigned int reference;
    RenderFloat4 color;
} RenderPreviewVertex;
typedef struct {
    RenderInt4 origin;
    RenderFloat4 fraction;
} RenderPreviewSpace;
typedef struct {
    unsigned int cell;
    float height;
    float temperature;
    float altitudeNoise;
} RenderWeatherColumn;

typedef struct {
    RenderFloat4 right;
    RenderFloat4 up;
    RenderFloat4 forward;
    RenderFloat4 projection;
    RenderFloat4 clip;
    RenderFloat4 clip2;
    RenderFloat4 fog;
    RenderFloat4 isolationLower;
    RenderFloat4 isolationUpper;
    RenderFloat4 viewport;
    RenderFloat4 previewRotation;
    unsigned int flags;
    unsigned int daylightLevel;
    unsigned int animationPhase;
    float fogStart;
    RenderFloat2 gridOffset;
    unsigned int isolationEnabled;
    unsigned int acceptedPreview;
} RenderCameraFrame;

typedef struct {
    RenderFloat4 lower;
    RenderFloat4 upper;
    RenderFloat4 color;
    unsigned int filled;
    unsigned int dashed;
    unsigned int reserved[2];
} RenderSelectionUniforms;

typedef struct {
    RenderFloat4 sky;
    RenderFloat4 horizon;
    RenderFloat4 cloudColor;
    RenderFloat4 celestial;
    RenderFloat4 weather;
    RenderFloat4 cloudOrigin;
    RenderFloat4 cloudGrid;
    RenderFloat4 sunrise;
    RenderFloat4 camera;
    unsigned int skyKind;
    unsigned int reserved[3];
} RenderAtmosphereUniforms;

typedef struct {
    RenderFloat4 position;
    RenderFloat4 color;
    unsigned int kind;
    unsigned int reserved[3];
} RenderEffectUniforms;

typedef struct {
    RenderFloat4 rect;
    RenderFloat2 atlasSize;
    float pixelsPerBlock;
    unsigned int textured;
} RenderMapUniforms;

#ifdef __METAL_VERSION__
#define STRUCTURA_ASSERT_SIZE(type, size) static_assert(sizeof(type) == size, #type)
#else
#define STRUCTURA_ASSERT_SIZE(type, size) _Static_assert(sizeof(type) == size, #type)
#endif
STRUCTURA_ASSERT_SIZE(RenderMaterialKind, 4);
STRUCTURA_ASSERT_SIZE(RenderTerrainQuad, 20);
STRUCTURA_ASSERT_SIZE(RenderModelQuad, 96);
STRUCTURA_ASSERT_SIZE(RenderObjectQuad, 112);
STRUCTURA_ASSERT_SIZE(RenderPartTransform, 48);
STRUCTURA_ASSERT_SIZE(RenderPreviewVertex, 48);
STRUCTURA_ASSERT_SIZE(RenderPreviewSpace, 32);
STRUCTURA_ASSERT_SIZE(RenderWeatherColumn, 16);
STRUCTURA_ASSERT_SIZE(RenderCameraFrame, 208);
STRUCTURA_ASSERT_SIZE(RenderSelectionUniforms, 64);
STRUCTURA_ASSERT_SIZE(RenderAtmosphereUniforms, 160);
STRUCTURA_ASSERT_SIZE(RenderEffectUniforms, 48);
STRUCTURA_ASSERT_SIZE(RenderMapUniforms, 32);
#undef STRUCTURA_ASSERT_SIZE

static inline RenderFloat4 RenderPreviewTranslation(RenderPreviewSpace space, RenderInt4 faceOrigin) {
#ifdef __METAL_VERSION__
    RenderFloat4 translation = RenderFloat4(space.origin + faceOrigin);
#else
    RenderFloat4 translation = __builtin_convertvector(space.origin + faceOrigin, RenderFloat4);
#endif
    return translation + space.fraction;
}

#ifdef __METAL_VERSION__
#define STRUCTURA_CONSTANT constant
#else
#define STRUCTURA_CONSTANT static const
#endif

STRUCTURA_CONSTANT unsigned int RenderDisableFaceShading = 1u << 1;
STRUCTURA_CONSTANT unsigned int RenderDisableAmbientOcclusion = 1u << 2;
STRUCTURA_CONSTANT unsigned int RenderHideCreatures = 1u << 3;
STRUCTURA_CONSTANT unsigned int RenderShowSurfaceGrid = 1u << 4;
STRUCTURA_CONSTANT unsigned int RenderDaylightPreview = 1u << 5;
STRUCTURA_CONSTANT unsigned int RenderOverworldSkyFallback = 1u << 6;
STRUCTURA_CONSTANT unsigned int RenderSavedLighting = 1u << 7;
STRUCTURA_CONSTANT unsigned int RenderMaterialKindMask = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreserveTextureAlpha = 4u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceTwoSided = 1u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceSingleSided = 2u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceLowAlphaCutoff = 4u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceBlend = 8u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceOpaque = 16u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceMipmap = 32u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceLegacyOpacity = 64u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceEmissive = 128u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceUnshaded = 256u;
STRUCTURA_CONSTANT unsigned int RenderSurfaceFadeFog = 512u;
STRUCTURA_CONSTANT float RenderLegacyOpacityLimit = 0.62f;
STRUCTURA_CONSTANT unsigned int RenderMapUnknownIndex = 32768u;
STRUCTURA_CONSTANT float RenderMapUnknownShade = 0.5f;
STRUCTURA_CONSTANT float RenderMapEmptyShade = 1.0f;

static inline unsigned int RenderSurfaceFlagsForTerrain(unsigned int mode) {
    switch (mode & 7u) {
        case 2u:
            return RenderSurfaceTwoSided | RenderSurfaceBlend | RenderSurfaceMipmap | RenderSurfaceLegacyOpacity;
        case 4u:
            return RenderSurfaceSingleSided | RenderSurfaceOpaque | RenderSurfaceMipmap;
        case 5u:
            return RenderSurfaceSingleSided | RenderSurfaceLowAlphaCutoff;
        case 6u:
            return RenderSurfaceSingleSided | RenderSurfaceBlend | RenderSurfaceMipmap;
        case 7u:
            return RenderSurfaceSingleSided | RenderSurfaceBlend | RenderSurfaceMipmap | RenderSurfaceLowAlphaCutoff;
        default:
            return RenderSurfaceSingleSided | RenderSurfaceMipmap;
    }
}

static inline float RenderSurfaceAlphaCutoff(unsigned int flags) {
    if ((flags & RenderSurfaceOpaque) != 0u || ((flags & RenderSurfaceBlend) != 0u && (flags & RenderSurfaceLowAlphaCutoff) == 0u))
        return 0.0f;
    return (flags & RenderSurfaceLowAlphaCutoff) != 0u ? 0.1f : 0.5f;
}

static inline float RenderSurfaceOpacity(float alpha, unsigned int flags) {
    return (flags & RenderSurfaceBlend) == 0           ? 1.0f
           : (flags & RenderSurfaceLegacyOpacity) != 0 ? (alpha < RenderLegacyOpacityLimit ? alpha : RenderLegacyOpacityLimit)
                                                       : alpha;
}
STRUCTURA_CONSTANT unsigned int RenderFaceClipFlag = 0x20000000u;
STRUCTURA_CONSTANT unsigned int RenderPositionLocalBits = 8u;
STRUCTURA_CONSTANT unsigned int RenderPositionYBits = 16u;
STRUCTURA_CONSTANT unsigned int RenderPositionYShift = RenderPositionLocalBits;
STRUCTURA_CONSTANT unsigned int RenderPositionZShift = RenderPositionYShift + RenderPositionYBits;
STRUCTURA_CONSTANT unsigned int RenderPositionLocalMask = (1u << RenderPositionLocalBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderPositionYMask = (1u << RenderPositionYBits) - 1u;
STRUCTURA_CONSTANT int RenderPositionYBias = 2048;
STRUCTURA_CONSTANT unsigned int RenderTextureBits = 16u;
STRUCTURA_CONSTANT unsigned int RenderTextureMask = (1u << RenderTextureBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderPortalTexture = 2u;
STRUCTURA_CONSTANT unsigned int RenderGatewayTexture = 3u;
STRUCTURA_CONSTANT unsigned int RenderTextureKindMask = 3u;
STRUCTURA_CONSTANT unsigned int RenderBlendMipmapShift = 2u;
STRUCTURA_CONSTANT unsigned int RenderPortalLayers = 15u;
STRUCTURA_CONSTANT unsigned int RenderGatewayLayers = 16u;
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceShift = RenderTextureBits;
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceBits = 3u;
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceMask = (1u << RenderTerrainFaceBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderTerrainKindShift = RenderTerrainFaceShift + RenderTerrainFaceBits;
STRUCTURA_CONSTANT unsigned int RenderTerrainBackFace = 1u << 22;
STRUCTURA_CONSTANT unsigned int RenderTerrainSavedLight = 1u << 31;
STRUCTURA_CONSTANT unsigned int RenderAmbientShift = 23u;
STRUCTURA_CONSTANT unsigned int RenderAmbientBits = 2u;
STRUCTURA_CONSTANT unsigned int RenderAmbientMask = (1u << RenderAmbientBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderBillboardLimit = 4096u;
STRUCTURA_CONSTANT unsigned int RenderFrameSlots = 3u;
STRUCTURA_CONSTANT unsigned int RenderEffectParticles = 64u;
STRUCTURA_CONSTANT unsigned int RenderLightningSegments = 16u;
STRUCTURA_CONSTANT unsigned int RenderFluidShape = 1u << 30;
STRUCTURA_CONSTANT unsigned int RenderFluidFlowFlag = 1u << 28;
STRUCTURA_CONSTANT unsigned int RenderFluidFlowShift = 23u;
STRUCTURA_CONSTANT unsigned int RenderFluidFlowMask = 255u;
STRUCTURA_CONSTANT unsigned int RenderMergedShape = 1u << 31;
STRUCTURA_CONSTANT unsigned int RenderMergedExtentBits = 4u;
STRUCTURA_CONSTANT unsigned int RenderMergedExtentMask = (1u << RenderMergedExtentBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderMergedFluidFlag = 1u << 16;
STRUCTURA_CONSTANT unsigned int RenderMergedFluidHeightShift = 9u;
STRUCTURA_CONSTANT unsigned int RenderLegacyWaterFlag = 1u << 8;
STRUCTURA_CONSTANT float RenderLegacyWaterHeight = 0.875f;
STRUCTURA_CONSTANT unsigned int RenderFluidCornerBits = 7u;
STRUCTURA_CONSTANT unsigned int RenderFluidCornerMask = (1u << RenderFluidCornerBits) - 1u;
STRUCTURA_CONSTANT float RenderShadeX = 0.75f;
STRUCTURA_CONSTANT float RenderShadeZ = 0.86f;
STRUCTURA_CONSTANT float RenderShadeDown = 0.55f;
STRUCTURA_CONSTANT float RenderAmbientStep = 0.2f;

STRUCTURA_CONSTANT unsigned int RenderOrthographicProjection = 1u;
STRUCTURA_CONSTANT unsigned int RenderShapeTagMask = 0xe0000000u;
STRUCTURA_CONSTANT unsigned int RenderFaceClipReservedMask = 0xfff00000u;
STRUCTURA_CONSTANT unsigned int RenderFaceClipBits = 5u;
STRUCTURA_CONSTANT unsigned int RenderFaceClipMask = (1u << RenderFaceClipBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderFaceClipScale = 16u;
STRUCTURA_CONSTANT unsigned int RenderCubeShape = 0u;
STRUCTURA_CONSTANT unsigned int RenderLegacyWaterShape = 1u;
STRUCTURA_CONSTANT unsigned int RenderModelShapeOffset = 2u;
STRUCTURA_CONSTANT unsigned int RenderLightCornerBits = 8u;
STRUCTURA_CONSTANT unsigned int RenderLightCornerMask = 255u;
STRUCTURA_CONSTANT unsigned int RenderLightRepeat = 0x01010101u;
STRUCTURA_CONSTANT unsigned int RenderMergedReservedMask = 0xfffe0000u;
STRUCTURA_CONSTANT unsigned int RenderMergedFluidReservedMask = 0xfe00u;
STRUCTURA_CONSTANT unsigned int RenderFluidReservedMask = 0x20000000u;
STRUCTURA_CONSTANT unsigned int RenderObjectSingleSided = 1u;
STRUCTURA_CONSTANT unsigned int RenderObjectBillboardShift = 1u;
STRUCTURA_CONSTANT unsigned int RenderObjectBillboardMask = 0x0fffffffu;
STRUCTURA_CONSTANT unsigned int RenderObjectSurfaceMask = 255u;
STRUCTURA_CONSTANT unsigned int RenderObjectSurfaceExtraMask = 768u;
STRUCTURA_CONSTANT unsigned int RenderObjectSurfaceExtraShift = 21u;
STRUCTURA_CONSTANT unsigned int RenderObjectCreature = 1u;
STRUCTURA_CONSTANT unsigned int RenderObjectSavedLight = 2u;
STRUCTURA_CONSTANT unsigned int RenderObjectOpacityFlag = 256u;
static inline float RenderObjectOpacity(unsigned int detail, unsigned int owner) {
    return (detail & RenderObjectCreature) != 0 && (owner & RenderObjectOpacityFlag) != 0 ? (float)(owner & 255u) / 255.0f : 1.0f;
}
STRUCTURA_CONSTANT unsigned int RenderObjectLowAlphaCutoff = 4u;
STRUCTURA_CONSTANT unsigned int RenderObjectLayerShift = 8u;
STRUCTURA_CONSTANT unsigned int RenderPreviewLayerShift = 16u;
static inline unsigned int RenderObjectBillboardIndex(unsigned int value) { return (value >> RenderObjectBillboardShift) & RenderObjectBillboardMask; }
static inline unsigned int RenderObjectSurfaceFlags(unsigned int flags, unsigned int detail) {
    return (detail & RenderObjectSurfaceMask & ~(RenderSurfaceSingleSided | RenderSurfaceTwoSided)) |
           ((flags >> RenderObjectSurfaceExtraShift) & RenderObjectSurfaceExtraMask) |
           ((flags & RenderObjectSingleSided) != 0 ? RenderSurfaceSingleSided : RenderSurfaceTwoSided);
}
STRUCTURA_CONSTANT unsigned int RenderPreviewModeMask = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreviewRemoved = 1u;
STRUCTURA_CONSTANT unsigned int RenderPreviewCommitted = 2u;
STRUCTURA_CONSTANT unsigned int RenderPreviewHidden = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreviewOverlay = 4u;
STRUCTURA_CONSTANT unsigned int RenderPreviewMetadataMask = 7u;
STRUCTURA_CONSTANT unsigned int RenderPreviewBillboardShift = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreviewBillboardMask = 8191u;
STRUCTURA_CONSTANT unsigned int RenderPreviewLightShift = 16u;
STRUCTURA_CONSTANT unsigned int RenderPreviewIntegerLimit = 0xffffffu;
STRUCTURA_CONSTANT unsigned int RenderPreviewSavedLight = 1u << 11;
STRUCTURA_CONSTANT unsigned int RenderPreviewBilinearLight = 1u << 12;
STRUCTURA_CONSTANT unsigned int RenderPreviewVertexCount = 6u;
STRUCTURA_CONSTANT unsigned int RenderPreviewTextureMask = 0x1ffffu;
STRUCTURA_CONSTANT unsigned int RenderPreviewStyleShift = 17u;
STRUCTURA_CONSTANT unsigned int RenderPreviewAOShift = 30u;
STRUCTURA_CONSTANT float RenderGuideChunk = 0.0f;
STRUCTURA_CONSTANT float RenderGuideSection = 1.0f;
STRUCTURA_CONSTANT float RenderGuideGrid = 2.0f;
STRUCTURA_CONSTANT float RenderGuideAxisX = 3.0f;
STRUCTURA_CONSTANT float RenderGuideAxisY = 4.0f;
STRUCTURA_CONSTANT float RenderGuideAxisZ = 5.0f;
STRUCTURA_CONSTANT float RenderGuideStructure = 6.0f;
STRUCTURA_CONSTANT float RenderGuideExpansion = 7.0f;

#undef STRUCTURA_CONSTANT

static inline unsigned int RenderFaceClipLowerU(unsigned int shape) { return shape & RenderFaceClipMask; }
static inline unsigned int RenderFaceClipUpperU(unsigned int shape) { return (shape >> RenderFaceClipBits) & RenderFaceClipMask; }
static inline unsigned int RenderFaceClipLowerV(unsigned int shape) { return (shape >> (RenderFaceClipBits * 2)) & RenderFaceClipMask; }
static inline unsigned int RenderFaceClipUpperV(unsigned int shape) { return (shape >> (RenderFaceClipBits * 3)) & RenderFaceClipMask; }
static inline unsigned int RenderPackFaceClip(unsigned int u0, unsigned int u1, unsigned int v0, unsigned int v1) {
    return RenderFaceClipFlag | u0 | (u1 << RenderFaceClipBits) | (v0 << (RenderFaceClipBits * 2)) | (v1 << (RenderFaceClipBits * 3));
}
static inline unsigned int RenderIsFaceClip(unsigned int shape) { return (shape & RenderShapeTagMask) == RenderFaceClipFlag; }
static inline unsigned int RenderValidFaceClip(unsigned int shape) {
    return (shape & RenderFaceClipReservedMask) == RenderFaceClipFlag && RenderFaceClipLowerU(shape) < RenderFaceClipUpperU(shape) &&
           RenderFaceClipUpperU(shape) <= RenderFaceClipScale && RenderFaceClipLowerV(shape) < RenderFaceClipUpperV(shape) &&
           RenderFaceClipUpperV(shape) <= RenderFaceClipScale;
}
static inline unsigned int RenderCornerLight(unsigned int light, unsigned int corner) {
    return (light >> (corner * RenderLightCornerBits)) & RenderLightCornerMask;
}
static inline unsigned int RenderPackCornerLight(unsigned int light, unsigned int corner) { return light << (corner * RenderLightCornerBits); }
static inline unsigned int RenderUniformCornerLight(unsigned int light) { return (light & RenderLightCornerMask) * RenderLightRepeat; }
static inline unsigned int RenderMergedWidth(unsigned int shape) { return (shape & RenderMergedExtentMask) + 1u; }
static inline unsigned int RenderMergedHeight(unsigned int shape) { return ((shape >> RenderMergedExtentBits) & RenderMergedExtentMask) + 1u; }
static inline unsigned int RenderPackMergedShape(unsigned int width, unsigned int height, unsigned int flags) {
    return RenderMergedShape | (width - 1u) | ((height - 1u) << RenderMergedExtentBits) | flags;
}

static inline unsigned int RenderPackPosition(unsigned int x, int y, unsigned int z) {
    return x | ((unsigned int)(y + RenderPositionYBias) << RenderPositionYShift) | (z << RenderPositionZShift);
}

static inline unsigned int RenderPositionX(unsigned int position) { return position & RenderPositionLocalMask; }
static inline int RenderPositionY(unsigned int position) { return (int)((position >> RenderPositionYShift) & RenderPositionYMask) - RenderPositionYBias; }
static inline unsigned int RenderPositionZ(unsigned int position) { return position >> RenderPositionZShift; }

static inline unsigned int RenderTerrainCorner(unsigned int surface, unsigned int vertexIndex) {
    unsigned int index = (surface & RenderTerrainBackFace) != 0 ? (4u - vertexIndex) & 3u : vertexIndex;
    unsigned int ao02 =
        ((surface >> RenderAmbientShift) & RenderAmbientMask) + ((surface >> (RenderAmbientShift + RenderAmbientBits * 2u)) & RenderAmbientMask);
    unsigned int ao13 = ((surface >> (RenderAmbientShift + RenderAmbientBits)) & RenderAmbientMask) +
                        ((surface >> (RenderAmbientShift + RenderAmbientBits * 3u)) & RenderAmbientMask);
    return (index + (unsigned int)(ao02 < ao13)) & 3u;
}

static inline RenderFloat2 RenderFaceClipLightUV(unsigned int shape, unsigned int corner) {
    RenderFloat2 result;
    result.x = (float)(corner == 1u || corner == 2u ? RenderFaceClipUpperU(shape) : RenderFaceClipLowerU(shape)) / (float)RenderFaceClipScale;
    result.y = (float)(corner >= 2u ? RenderFaceClipUpperV(shape) : RenderFaceClipLowerV(shape)) / (float)RenderFaceClipScale;
    return result;
}

static inline RenderFloat2 RenderPreviewClippedLightUV(RenderFloat2 textureUV) {
    RenderFloat2 result;
    result.x = textureUV.x;
    result.y = 1.0f - textureUV.y;
    return result;
}

static inline unsigned int RenderPackPreviewFlags(unsigned int surface, unsigned int hasLight, unsigned int bilinear) {
    return surface | (hasLight != 0u ? RenderPreviewSavedLight | (bilinear != 0u ? RenderPreviewBilinearLight : 0u) : 0u);
}
static inline unsigned int RenderPreviewSurfaceFlags(unsigned int flags) { return flags & ~(RenderPreviewSavedLight | RenderPreviewBilinearLight); }
static inline unsigned int RenderPreviewHasLight(unsigned int flags) { return (flags & RenderPreviewSavedLight) != 0u; }
static inline unsigned int RenderPreviewInterpolatesLight(unsigned int flags) { return (flags & RenderPreviewBilinearLight) != 0u; }
static inline unsigned int RenderPreviewPackedStyle(unsigned int texture, unsigned int flags, unsigned int ambient) {
    return (texture & RenderPreviewTextureMask) | ((flags & 0x1fffu) << RenderPreviewStyleShift) | ((ambient & 3u) << RenderPreviewAOShift);
}
static inline unsigned int RenderPreviewPackedReference(unsigned int reference, unsigned int flags) {
    return (reference & RenderPreviewIntegerLimit) | ((flags >> RenderPreviewLayerShift) << 24u);
}
static inline unsigned int RenderPreviewVertexFlags(unsigned int style, unsigned int reference) {
    return ((style >> RenderPreviewStyleShift) & 0x1fffu) | ((reference >> 24u) << RenderPreviewLayerShift);
}
static inline int RenderPreviewTexture(unsigned int style) {
    unsigned int texture = style & RenderPreviewTextureMask;
    return texture == RenderPreviewTextureMask ? -1 : (int)texture;
}
static inline float RenderPreviewAmbient(unsigned int style) { return 1.0f - (float)(style >> RenderPreviewAOShift) * RenderAmbientStep; }
static inline unsigned int RenderPackPreviewReference(unsigned int metadata, unsigned int billboard, unsigned int sample) {
    return (metadata & RenderPreviewMetadataMask) | ((billboard & RenderPreviewBillboardMask) << RenderPreviewBillboardShift) |
           ((sample & RenderLightCornerMask) << RenderPreviewLightShift);
}
static inline unsigned int RenderPreviewMetadata(unsigned int reference) { return reference & RenderPreviewMetadataMask; }
static inline unsigned int RenderPreviewMode(unsigned int reference) { return reference & RenderPreviewModeMask; }
static inline unsigned int RenderPreviewBillboard(unsigned int reference) { return (reference >> RenderPreviewBillboardShift) & RenderPreviewBillboardMask; }
static inline unsigned int RenderPreviewLightSample(unsigned int reference) { return (reference >> RenderPreviewLightShift) & RenderLightCornerMask; }
static inline unsigned int RenderPreviewFaceBase(unsigned int vertexIndex) { return vertexIndex - vertexIndex % RenderPreviewVertexCount; }
static inline unsigned int RenderPreviewCorner(unsigned int vertexIndex) {
    return vertexIndex < 3u ? vertexIndex : vertexIndex == 3u ? 0u : vertexIndex == 4u ? 2u : 3u;
}
static inline unsigned int RenderPreviewVertexLight(unsigned int light, unsigned int surface, unsigned int vertexIndex, unsigned int bilinear) {
    return RenderCornerLight(light, bilinear != 0u ? vertexIndex % 4u : RenderTerrainCorner(surface, RenderPreviewCorner(vertexIndex)));
}
static inline unsigned int RenderPreviewCornerLights(unsigned int a, unsigned int b, unsigned int c, unsigned int d) {
    return RenderPackCornerLight(RenderPreviewLightSample(a), 0u) | RenderPackCornerLight(RenderPreviewLightSample(b), 1u) |
           RenderPackCornerLight(RenderPreviewLightSample(c), 2u) | RenderPackCornerLight(RenderPreviewLightSample(d), 3u);
}

static inline float RenderDaylightScale(unsigned int flags, unsigned int daylightLevel) {
    return (flags & RenderDaylightPreview) != 0 ? (float)daylightLevel / 255.0f : 1.0f;
}

static inline float RenderFallbackLight(unsigned int flags, unsigned int daylightLevel) {
    return (flags & RenderSavedLighting) != 0 ? 1.0f : RenderDaylightScale(flags, daylightLevel);
}

static inline float RenderFaceShade(unsigned int face) {
    return face == 3 ? 1.0f : face == 2 ? RenderShadeDown : face < 2 ? RenderShadeX : face < 6 ? RenderShadeZ : 1.0f;
}

static inline float RenderNormalShade(float x, float y, float z) {
    return x * x * RenderShadeX + z * z * RenderShadeZ + y * y * (y >= 0 ? 1.0f : RenderShadeDown);
}

#ifdef __METAL_VERSION__
#define STRUCTURA_SIN metal::sin
#define STRUCTURA_COS metal::cos
#define STRUCTURA_SQRT metal::sqrt
#define STRUCTURA_FLOOR metal::floor
#else
#include <math.h>
#define STRUCTURA_SIN sinf
#define STRUCTURA_COS cosf
#define STRUCTURA_SQRT sqrtf
#define STRUCTURA_FLOOR floorf
#endif

static inline RenderFloat2 RenderFluidUV(unsigned int shape, unsigned int surface, unsigned int face, float x, float y, float z, RenderFloat2 uv) {
    if (face < 2 || face > 3) {
        uv.x *= 0.5f;
        uv.y = (1.0f - y) * 0.5f;
    } else if (face == 3 && (shape & RenderFluidFlowFlag) != 0) {
        float angle = (float)((surface >> RenderFluidFlowShift) & RenderFluidFlowMask) * (6.28318530718f / 256.0f);
        float s = STRUCTURA_SIN(angle) * 0.5f;
        float c = STRUCTURA_COS(angle) * 0.5f;
        uv.x = 0.5f + (x - 0.5f) * c + (z - 0.5f) * s;
        uv.y = 0.5f + (z - 0.5f) * c - (x - 0.5f) * s;
    }
    return uv;
}

typedef struct {
    float x;
    float y;
    float z;
} RenderPoint;

static inline RenderFloat4 RenderBillboardPoint(RenderFloat4 point, RenderPartTransform transform) {
    RenderFloat4 result;
    result.x = transform.x.x * point.x + transform.x.y * point.y + transform.x.z * point.z + transform.x.w;
    result.y = transform.y.x * point.x + transform.y.y * point.y + transform.y.z * point.z + transform.y.w;
    result.z = transform.z.x * point.x + transform.z.y * point.y + transform.z.z * point.z + transform.z.w;
    result.w = point.w;
    return result;
}

static inline RenderPoint RenderPortalColor(unsigned int layer) {
    const float colors[16][3] = {
        {0.022087f, 0.098399f, 0.110818f}, {0.011892f, 0.095924f, 0.089485f}, {0.027636f, 0.101689f, 0.100326f}, {0.046564f, 0.109883f, 0.114838f},
        {0.064901f, 0.117696f, 0.097189f}, {0.063761f, 0.086895f, 0.123646f}, {0.084817f, 0.111994f, 0.166380f}, {0.097489f, 0.154120f, 0.091064f},
        {0.106152f, 0.131144f, 0.195191f}, {0.097721f, 0.110188f, 0.187229f}, {0.133516f, 0.138278f, 0.148582f}, {0.070006f, 0.243332f, 0.235792f},
        {0.196766f, 0.142899f, 0.214696f}, {0.047281f, 0.315338f, 0.321970f}, {0.204675f, 0.390010f, 0.302066f}, {0.080955f, 0.314821f, 0.661491f}};
    unsigned int index = layer < 16u ? layer : 0u;
    RenderPoint color;
    color.x = colors[index][0];
    color.y = colors[index][1];
    color.z = colors[index][2];
    return color;
}

static inline RenderFloat2 RenderPortalCoordinates(float x, float y, unsigned int layer, float time) {
    float value = (float)layer;
    float angle = (value * value * 4321.0f + value * 9.0f) * 2.0f * 0.017453292519943295f;
    float c = STRUCTURA_COS(angle), s = STRUCTURA_SIN(angle), scale = 4.5f - value / 4.0f;
    RenderFloat2 coordinates;
    coordinates.x = (x * c - y * s) * scale + 8.5f / value + 0.25f;
    coordinates.y = (x * s + y * c) * scale + (2.0f + value / 1.5f) * time * 0.75f + 0.25f;
    return coordinates;
}

static inline RenderPoint RenderEffectPosition(unsigned int kind, unsigned int particle, float radius, float time) {
    float seed = (float)particle * 0.61803399f;
    seed -= STRUCTURA_FLOOR(seed);
    float angle = (float)particle * 2.39996323f, phase = seed + time * 0.35f;
    phase -= STRUCTURA_FLOOR(phase);
    RenderPoint point;
    if (kind == 1) {
        float segment = (float)particle, pulse = STRUCTURA_FLOOR(time * 3.0f);
        point.x = STRUCTURA_SIN(segment * 2.7f + pulse) * 0.45f;
        point.y = segment * 1.5f;
        point.z = STRUCTURA_COS(segment * 1.7f + pulse) * 0.25f;
    } else {
        float distance = kind == 0 ? STRUCTURA_SQRT(seed) * radius : phase * 0.35f;
        float turn = angle + (kind == 0 ? time * 0.08f : 0);
        point.x = STRUCTURA_COS(turn) * distance;
        point.y = kind == 0 ? 0.15f + phase * 0.65f : phase * 2.0f;
        point.z = STRUCTURA_SIN(turn) * distance;
    }
    return point;
}

#undef STRUCTURA_SIN
#undef STRUCTURA_COS
#undef STRUCTURA_SQRT
#undef STRUCTURA_FLOOR
