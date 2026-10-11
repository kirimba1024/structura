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
STRUCTURA_CONSTANT unsigned int RenderMaterialKindMask = 3u;
STRUCTURA_CONSTANT unsigned int RenderPreserveTextureAlpha = 4u;
STRUCTURA_CONSTANT float RenderShadeX = 0.75f;
STRUCTURA_CONSTANT float RenderShadeZ = 0.86f;
STRUCTURA_CONSTANT float RenderShadeDown = 0.55f;
STRUCTURA_CONSTANT float RenderAmbientStep = 0.2f;

#undef STRUCTURA_CONSTANT

static inline float RenderFaceShade(unsigned int face) {
    return face == 3 ? 1.0f : face == 2 ? RenderShadeDown : face < 2 ? RenderShadeX : face < 6 ? RenderShadeZ : 1.0f;
}

static inline float RenderNormalShade(float x,float y,float z) {
    return x*x*RenderShadeX+z*z*RenderShadeZ+y*y*(y >= 0 ? 1.0f : RenderShadeDown);
}
