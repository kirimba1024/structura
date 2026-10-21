#pragma once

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
STRUCTURA_CONSTANT unsigned int RenderEntityAnimation = 1u << 6;
STRUCTURA_CONSTANT unsigned int RenderSavedLighting = 1u << 7;
STRUCTURA_CONSTANT unsigned int RenderMaterialKindMask = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreserveTextureAlpha = 4u;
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
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceShift = RenderTextureBits;
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceBits = 3u;
STRUCTURA_CONSTANT unsigned int RenderTerrainFaceMask = (1u << RenderTerrainFaceBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderTerrainKindShift = RenderTerrainFaceShift + RenderTerrainFaceBits;
STRUCTURA_CONSTANT unsigned int RenderTerrainBackFace = 1u << 22;
STRUCTURA_CONSTANT unsigned int RenderTerrainSavedLight = 1u << 31;
STRUCTURA_CONSTANT unsigned int RenderAmbientShift = 23u;
STRUCTURA_CONSTANT unsigned int RenderAmbientBits = 2u;
STRUCTURA_CONSTANT unsigned int RenderAmbientMask = (1u << RenderAmbientBits) - 1u;
STRUCTURA_CONSTANT unsigned int RenderMotionLimit = 4096u;
STRUCTURA_CONSTANT unsigned int RenderFrameSlots = 3u;
STRUCTURA_CONSTANT unsigned int RenderEffectParticles = 64u;
STRUCTURA_CONSTANT unsigned int RenderLightningSegments = 16u;
STRUCTURA_CONSTANT unsigned int RenderFluidShape = 1u << 30;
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

#undef STRUCTURA_CONSTANT

static inline unsigned int RenderPackPosition(unsigned int x,int y,unsigned int z) {
    return x | ((unsigned int)(y + RenderPositionYBias) << RenderPositionYShift) | (z << RenderPositionZShift);
}

static inline unsigned int RenderPositionX(unsigned int position) { return position & RenderPositionLocalMask; }
static inline int RenderPositionY(unsigned int position) { return (int)((position >> RenderPositionYShift) & RenderPositionYMask) - RenderPositionYBias; }
static inline unsigned int RenderPositionZ(unsigned int position) { return position >> RenderPositionZShift; }

static inline float RenderDaylightScale(unsigned int flags) {
    return (flags & RenderDaylightPreview) != 0 ? (float)((flags >> 8) & 255u)/255.0f : 1.0f;
}

static inline float RenderFaceShade(unsigned int face) {
    return face == 3 ? 1.0f : face == 2 ? RenderShadeDown : face < 2 ? RenderShadeX : face < 6 ? RenderShadeZ : 1.0f;
}

static inline float RenderNormalShade(float x,float y,float z) {
    return x*x*RenderShadeX+z*z*RenderShadeZ+y*y*(y >= 0 ? 1.0f : RenderShadeDown);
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

typedef struct { float x; float y; float z; } RenderPoint;

static inline RenderPoint RenderEffectPosition(unsigned int kind,unsigned int particle,float radius,float time) {
    float seed = (float)particle*0.61803399f;
    seed -= STRUCTURA_FLOOR(seed);
    float angle = (float)particle*2.39996323f,phase = seed+time*0.35f;
    phase -= STRUCTURA_FLOOR(phase);
    RenderPoint point;
    if (kind == 1) {
        float segment = (float)particle,pulse = STRUCTURA_FLOOR(time*3.0f);
        point.x = STRUCTURA_SIN(segment*2.7f+pulse)*0.45f;
        point.y = segment*1.5f;
        point.z = STRUCTURA_COS(segment*1.7f+pulse)*0.25f;
    } else {
        float distance = kind == 0 ? STRUCTURA_SQRT(seed)*radius : phase*0.35f;
        float turn = angle+(kind == 0 ? time*0.08f : 0);
        point.x = STRUCTURA_COS(turn)*distance;
        point.y = kind == 0 ? 0.15f+phase*0.65f : phase*2.0f;
        point.z = STRUCTURA_SIN(turn)*distance;
    }
    return point;
}

#undef STRUCTURA_SIN
#undef STRUCTURA_COS
#undef STRUCTURA_SQRT
#undef STRUCTURA_FLOOR
