#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <math.h>

#define WC 64
#define WB 1024
#define NS 24
#define H 384

enum { AIR, STONE, DEEPSLATE, DIRT, GRASS, SAND, WATER, LOG, LEAVES, PLANT, GRAVEL, ANDESITE, DIORITE, GRANITE,
       COAL, IRON, COPPER, GOLD, REDSTONE, DIAMOND, LAPIS, TUFF, NMAT };
enum { F_AIR = 1, F_OPAQUE = 2, F_TRANSLUCENT = 4 };

static uint8_t flags[NMAT];
static uint32_t colors[NMAT];

typedef struct {
    uint8_t bits;
    uint16_t uniform;
    uint16_t count;
    uint64_t mask;
    uint16_t *palette;
    uint8_t *paletteFlags;
    uint64_t *words;
} Section;

typedef struct { Section s[NS]; } Chunk;

static Chunk *chunks;
static int16_t *fieldGround, *fieldTop;
static uint16_t *fieldGroundId, *fieldTopId;
static uint32_t *fieldColor;
static uint16_t wordIndex[13][4096];
static uint8_t wordShift[13][4096];
static size_t packedBytes;
static double packSeconds;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}

static inline uint32_t hash(uint32_t x, uint32_t y, uint32_t z) {
    uint32_t h = x * 0x8da6b343u ^ y * 0xd8163841u ^ z * 0xcb1ab31fu;
    h ^= h >> 13; h *= 0x5bd1e995u; h ^= h >> 15;
    return h;
}

static inline float lattice(int x, int y, int z) { return (hash(x, y, z) & 0xffff) / 65535.0f; }
static inline float smooth(float t) { return t * t * (3 - 2 * t); }

static float noise2(float x, float z, int seed) {
    int x0 = (int)floorf(x), z0 = (int)floorf(z);
    float u = smooth(x - x0), v = smooth(z - z0);
    float a = lattice(x0, seed, z0), b = lattice(x0 + 1, seed, z0), c = lattice(x0, seed, z0 + 1), d = lattice(x0 + 1, seed, z0 + 1);
    return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v;
}

static float noise3(float x, float y, float z) {
    int x0 = (int)floorf(x), y0 = (int)floorf(y), z0 = (int)floorf(z);
    float u = smooth(x - x0), v = smooth(y - y0), w = smooth(z - z0), r[2];
    for (int k = 0; k < 2; k++) {
        float a = lattice(x0, y0 + 7919, z0 + k), b = lattice(x0 + 1, y0 + 7919, z0 + k);
        float c = lattice(x0, y0 + 7920, z0 + k), d = lattice(x0 + 1, y0 + 7920, z0 + k);
        r[k] = (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v;
    }
    return r[0] + (r[1] - r[0]) * w;
}

static int surface(int x, int z) {
    float n = noise2(x / 192.0f, z / 192.0f, 1) * 0.55f + noise2(x / 64.0f, z / 64.0f, 2) * 0.3f + noise2(x / 16.0f, z / 16.0f, 3) * 0.15f;
    return 104 + (int)(n * n * 150.0f);
}

static inline int tree(int x, int z) { return hash(x, 31337, z) % 41 == 0; }

static uint16_t voxel(int x, int y, int z, int h) {
    if (y > h) {
        if (y <= 126) return WATER;
        if (h > 127) {
            for (int dz = -2; dz <= 2; dz++) for (int dx = -2; dx <= 2; dx++) {
                int tx = x + dx, tz = z + dz;
                if (!tree(tx, tz)) continue;
                int th = surface(tx, tz);
                if (th <= 127) continue;
                if (dx == 0 && dz == 0 && y <= th + 5) return LOG;
                int layer = y - (th + 4);
                if (layer >= 0 && layer <= 3 && abs(dx) + abs(dz) <= 4 - layer && !(dx == 0 && dz == 0 && layer < 2)) return LEAVES;
            }
            if (y == h + 1 && hash(x, 99, z) % 5 == 0) return PLANT;
        }
        return AIR;
    }
    if (y == h) return h <= 128 ? SAND : GRASS;
    if (y >= h - 3) return h <= 128 ? SAND : DIRT;
    if (y < h - 6 && y > 8) {
        float c = noise3(x / 24.0f, y / 16.0f, z / 24.0f);
        if (fabsf(c - 0.5f) < 0.035f) return AIR;
    }
    uint32_t r = hash(x >> 2, y >> 2, z >> 2) % 97;
    uint16_t base = y < 64 ? DEEPSLATE : STONE;
    static const uint16_t ores[23] = { GRAVEL, GRAVEL, GRAVEL, ANDESITE, ANDESITE, ANDESITE, DIORITE, DIORITE, DIORITE, GRANITE, GRANITE, GRANITE,
                                       COAL, COAL, IRON, IRON, COPPER, GOLD, REDSTONE, DIAMOND, LAPIS, TUFF, TUFF };
    static const int16_t limits[23] = { H, H, H, H, H, H, H, H, H, H, H, H, H, H, H, H, H, 96, 80, 72, 100, 64, 64 };
    return r < 23 && y < limits[r] ? ores[r] : base;
}

static inline unsigned extract(const Section *s, unsigned i) {
    return (unsigned)((s->words[wordIndex[s->bits][i]] >> wordShift[s->bits][i]) & s->mask);
}

static void buildSection(Section *s, const uint16_t *dense) {
    uint16_t local[NMAT], palette[NMAT], indices[4096];
    int count = 0;
    memset(local, 0xff, sizeof local);
    for (int i = 0; i < 4096; i++) {
        uint16_t id = dense[i];
        if (local[id] == 0xffff) { local[id] = count; palette[count++] = id; }
        indices[i] = local[id];
    }
    memset(s, 0, sizeof *s);
    s->count = count;
    if (count == 1) { s->uniform = palette[0]; return; }
    int bits = 4;
    while ((1 << bits) < count) bits++;
    int perWord = 64 / bits, words = (4096 + perWord - 1) / perWord;
    s->bits = bits; s->mask = (1ull << bits) - 1;
    s->palette = malloc(count * sizeof(uint16_t));
    s->paletteFlags = malloc(count);
    for (int i = 0; i < count; i++) { s->palette[i] = palette[i]; s->paletteFlags[i] = flags[palette[i]]; }
    s->words = calloc(words, 8);
    double start = now();
    for (int i = 0; i < 4096; i++) s->words[wordIndex[bits][i]] |= (uint64_t)indices[i] << wordShift[bits][i];
    packSeconds += now() - start;
    packedBytes += words * 8 + count * 3;
    for (int i = 0; i < 4096; i++) if (s->palette[extract(s, i)] != dense[i]) { fprintf(stderr, "pack mismatch\n"); exit(1); }
}

static inline Chunk *chunkAt(int cx, int cz) { return &chunks[(cx & 63) + (cz & 63) * WC]; }
static inline int fieldIndex(int x, int z) { return (x & 1023) + (z & 1023) * WB; }

static inline uint16_t blockAt(int x, int y, int z) {
    const Section *s = &chunkAt(x >> 4, z >> 4)->s[y >> 4];
    if (s->bits == 0) return s->uniform;
    return s->palette[extract(s, (x & 15) + (z & 15) * 16 + (y & 15) * 256)];
}

static void summarize(int cx, int cz) {
    const Chunk *c = chunkAt(cx, cz);
    for (int lz = 0; lz < 16; lz++) for (int lx = 0; lx < 16; lx++) {
        int top = -1, ground = -1; uint16_t topId = 0, groundId = 0;
        unsigned base = lx + lz * 16;
        for (int sy = NS - 1; sy >= 0; sy--) {
            const Section *s = &c->s[sy];
            if (s->bits == 0) {
                uint8_t f = flags[s->uniform];
                if (f & F_AIR) continue;
                if (top < 0) { top = sy * 16 + 15; topId = s->uniform; }
                if (f & F_OPAQUE) { ground = sy * 16 + 15; groundId = s->uniform; goto done; }
                continue;
            }
            for (int y = 15; y >= 0; y--) {
                unsigned local = extract(s, base + y * 256);
                uint8_t f = s->paletteFlags[local];
                if (f & F_AIR) continue;
                if (top < 0) { top = sy * 16 + y; topId = s->palette[local]; }
                if (f & F_OPAQUE) { ground = sy * 16 + y; groundId = s->palette[local]; goto done; }
            }
        }
    done:;
        int i = fieldIndex(cx * 16 + lx, cz * 16 + lz);
        fieldTop[i] = top; fieldTopId[i] = topId; fieldGround[i] = ground; fieldGroundId[i] = groundId;
    }
}

static inline uint32_t shade(uint32_t color, int multiplier) {
    uint32_t r = (color & 255) * multiplier / 255, g = (color >> 8 & 255) * multiplier / 255, b = (color >> 16 & 255) * multiplier / 255;
    return r | g << 8 | b << 16 | 0xff000000u;
}

static void colorize(int cx, int cz, uint32_t *mips) {
    uint32_t tile[256];
    for (int lz = 0; lz < 16; lz++) for (int lx = 0; lx < 16; lx++) {
        int x = cx * 16 + lx, z = cz * 16 + lz, i = fieldIndex(x, z);
        int ground = fieldGround[i], north = fieldGround[fieldIndex(x, z - 1)];
        uint32_t color = shade(colors[fieldGroundId[i]], ground > north ? 255 : ground < north ? 180 : 220);
        if (fieldTop[i] > ground) {
            uint32_t over = colors[fieldTopId[i]];
            int depth = fieldTop[i] - ground, alpha = fieldTopId[i] == WATER ? (depth > 12 ? 230 : 110 + depth * 10) : 150;
            uint32_t r = ((over & 255) * alpha + (color & 255) * (255 - alpha)) / 255;
            uint32_t g = ((over >> 8 & 255) * alpha + (color >> 8 & 255) * (255 - alpha)) / 255;
            uint32_t b = ((over >> 16 & 255) * alpha + (color >> 16 & 255) * (255 - alpha)) / 255;
            color = r | g << 8 | b << 16 | 0xff000000u;
        }
        tile[lx + lz * 16] = fieldColor[i] = color;
    }
    const uint32_t *source = tile; int side = 16, offset = 0;
    while (side > 1) {
        int half = side / 2;
        for (int y = 0; y < half; y++) for (int x = 0; x < half; x++) {
            uint32_t sum[4] = {0, 0, 0, 0};
            for (int k = 0; k < 4; k++) {
                uint32_t p = source[(x * 2 + (k & 1)) + (y * 2 + (k >> 1)) * side];
                sum[0] += p & 255; sum[1] += p >> 8 & 255; sum[2] += p >> 16 & 255; sum[3] += p >> 24;
            }
            mips[offset + x + y * half] = (sum[0] / 4) | (sum[1] / 4) << 8 | (sum[2] / 4) << 16 | (sum[3] / 4) << 24;
        }
        source = mips + offset; offset += half * half; side = half;
    }
}

static void sliceXY(int x0, int z, uint16_t *image) {
    int lz = z & 15, cz = z >> 4;
    for (int column = 0; column < WC; column++) {
        const Chunk *c = chunkAt((x0 >> 4) + column, cz);
        for (int sy = 0; sy < NS; sy++) {
            const Section *s = &c->s[sy];
            for (int y = 0; y < 16; y++) {
                uint16_t *row = image + column * 16 + (H - 1 - (sy * 16 + y)) * WB;
                if (s->bits == 0) { for (int x = 0; x < 16; x++) row[x] = s->uniform; continue; }
                unsigned base = lz * 16 + y * 256;
                for (int x = 0; x < 16; x++) row[x] = s->palette[extract(s, base + x)];
            }
        }
    }
}

static void sliceZY(int x, int z0, uint16_t *image) {
    int lx = x & 15, cx = x >> 4;
    for (int column = 0; column < WC; column++) {
        const Chunk *c = chunkAt(cx, (z0 >> 4) + column);
        for (int sy = 0; sy < NS; sy++) {
            const Section *s = &c->s[sy];
            for (int y = 0; y < 16; y++) {
                uint16_t *row = image + column * 16 + (H - 1 - (sy * 16 + y)) * WB;
                if (s->bits == 0) { for (int z = 0; z < 16; z++) row[z] = s->uniform; continue; }
                unsigned base = lx + y * 256;
                for (int z = 0; z < 16; z++) row[z] = s->palette[extract(s, base + z * 16)];
            }
        }
    }
}

static long projectionTests, projectionVisits;

static inline void probe(const Chunk *c, unsigned base, int top, uint64_t *alive, int16_t *lowest, uint16_t *image, int16_t *depths, int px, int d) {
    int low = *lowest;
    projectionVisits++;
    for (int w = low >> 6; w <= top >> 6; w++) {
        uint64_t m = alive[w];
        if (w == top >> 6 && (top & 63) != 63) m &= (2ull << (top & 63)) - 1;
        while (m) {
            int y = w * 64 + __builtin_ctzll(m);
            m &= m - 1;
            projectionTests++;
            const Section *s = &c->s[y >> 4];
            uint16_t id = s->bits == 0 ? s->uniform : s->palette[extract(s, base + (y & 15) * 256)];
            if (flags[id] & F_AIR) continue;
            image[px + (H - 1 - y) * WB] = id;
            depths[px + (H - 1 - y) * WB] = d;
            alive[w] &= ~(1ull << (y & 63));
        }
    }
    while (low < H && !(alive[low >> 6] >> (low & 63) & 1)) low++;
    *lowest = low;
}

static void projectNorth(int x0, int z0, int count, uint16_t *image, int16_t *depths, int px0) {
    static uint64_t alive[WB][6];
    static int16_t lowest[WB];
    memset(alive, 0xff, sizeof(uint64_t) * 6 * count);
    memset(lowest, 0, sizeof(int16_t) * count);
    for (int d = 0; d < WB; d++) {
        int z = z0 + d;
        const int16_t *row = fieldTop + (z & 1023) * WB;
        for (int i = 0; i < count; i++) {
            int x = x0 + i, top = row[x & 1023];
            if (top < lowest[i]) continue;
            probe(chunkAt(x >> 4, z >> 4), (x & 15) + (z & 15) * 16, top, alive[i], &lowest[i], image, depths, px0 + i, d);
        }
    }
}

static void projectEast(int x0, int z0, int count, uint16_t *image, int16_t *depths, int px0) {
    for (int i = 0; i < count; i++) {
        uint64_t alive[6];
        int16_t lowest = 0;
        memset(alive, 0xff, sizeof alive);
        int z = z0 + i;
        const int16_t *row = fieldTop + (z & 1023) * WB;
        for (int d = 0; d < WB && lowest < H; d++) {
            int x = x0 + d, top = row[x & 1023];
            if (top < lowest) continue;
            probe(chunkAt(x >> 4, z >> 4), (x & 15) + (z & 15) * 16, top, alive, &lowest, image, depths, px0 + i, d);
        }
    }
}

static void projectionNaive(int x0, int z0, int east, uint16_t *image, int16_t *depths) {
    for (int px = 0; px < WB; px++) for (int y = 0; y < H; y++) {
        for (int d = 0; d < WB; d++) {
            int x = east ? x0 + d : x0 + px, z = east ? z0 + px : z0 + d;
            const Section *s = &chunkAt(x >> 4, z >> 4)->s[y >> 4];
            if (s->bits == 0 && (flags[s->uniform] & F_AIR)) { d += 15 - ((east ? x : z) & 15); continue; }
            uint16_t id = s->bits == 0 ? s->uniform : s->palette[extract(s, (x & 15) + (z & 15) * 16 + (y & 15) * 256)];
            if (flags[id] & F_AIR) continue;
            image[px + (H - 1 - y) * WB] = id; depths[px + (H - 1 - y) * WB] = d;
            break;
        }
    }
}

static void clearStrip(int cx, int cz, int alongX) {
    for (int k = 0; k < WC; k++) {
        int x = (alongX ? cx + k : cx) * 16, z = (alongX ? cz : cz + k) * 16;
        for (int lz = 0; lz < 16; lz++) {
            int i = fieldIndex(x, z + lz);
            memset(fieldTop + i, 0xff, 32); memset(fieldGround + i, 0xff, 32);
            memset(fieldTopId + i, 0, 32); memset(fieldGroundId + i, 0, 32);
        }
    }
}

static int compare(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static double median(double *v, int n) { qsort(v, n, sizeof(double), compare); return v[n / 2]; }
static double percentile(double *v, int n, double p) { qsort(v, n, sizeof(double), compare); int i = (int)ceil(n * p) - 1; return v[i < 0 ? 0 : i]; }

int main(void) {
    for (int bits = 4; bits <= 12; bits++) {
        int perWord = 64 / bits;
        for (int i = 0; i < 4096; i++) { wordIndex[bits][i] = i / perWord; wordShift[bits][i] = i % perWord * bits; }
    }
    for (int i = 0; i < NMAT; i++) { flags[i] = F_OPAQUE; colors[i] = 0xff000000u | hash(i, 1, 2) % 0xffffff; }
    flags[AIR] = F_AIR; flags[WATER] = F_TRANSLUCENT; flags[LEAVES] = F_TRANSLUCENT; flags[PLANT] = F_TRANSLUCENT;

    chunks = calloc(WC * WC, sizeof(Chunk));
    fieldGround = malloc(WB * WB * 2); fieldTop = malloc(WB * WB * 2);
    fieldGroundId = malloc(WB * WB * 2); fieldTopId = malloc(WB * WB * 2); fieldColor = malloc(WB * WB * 4);
    uint16_t (*dense)[4096] = malloc(NS * 4096 * 2);
    int *heights = malloc(WB * WB * sizeof(int));
    int mixed = 0, uniform = 0, paletteTotal = 0, paletteMax = 0;
    double generation = now();
    for (int z = 0; z < WB; z++) for (int x = 0; x < WB; x++) heights[x + z * WB] = surface(x, z);
    for (int cz = 0; cz < WC; cz++) for (int cx = 0; cx < WC; cx++) {
        for (int lz = 0; lz < 16; lz++) for (int lx = 0; lx < 16; lx++) {
            int x = cx * 16 + lx, z = cz * 16 + lz, h = heights[x + z * WB];
            for (int y = 0; y < H; y++) dense[y >> 4][lx + lz * 16 + (y & 15) * 256] = voxel(x, y, z, h);
        }
        for (int sy = 0; sy < NS; sy++) {
            Section *s = &chunkAt(cx, cz)->s[sy];
            buildSection(s, dense[sy]);
            if (s->bits) { mixed++; paletteTotal += s->count; if (s->count > paletteMax) paletteMax = s->count; } else uniform++;
        }
    }
    generation = now() - generation;

    double *samples = malloc(WC * WC * sizeof(double));
    memset(fieldTop, 0xff, WB * WB * 2); memset(fieldGround, 0xff, WB * WB * 2);
    memset(fieldTopId, 0, WB * WB * 2); memset(fieldGroundId, 0, WB * WB * 2); memset(fieldColor, 0, WB * WB * 4);
    double start = now();
    for (int cz = 0; cz < WC; cz++) for (int cx = 0; cx < WC; cx++) {
        double t = now(); summarize(cx, cz); samples[cx + cz * WC] = (now() - t) * 1e6;
    }
    double summarizeTotal = (now() - start) * 1e3;
    double summarizeMedian = median(samples, WC * WC), summarizeP95 = percentile(samples, WC * WC, 0.95), summarizeMax = samples[WC * WC - 1];

    long errors = 0, water = 0, overlay = 0;
    for (int z = 0; z < WB; z += 3) for (int x = 0; x < WB; x += 3) {
        int top = -1, ground = -1;
        for (int y = H - 1; y >= 0; y--) {
            uint8_t f = flags[blockAt(x, y, z)];
            if (f & F_AIR) continue;
            if (top < 0) top = y;
            if (f & F_OPAQUE) { ground = y; break; }
        }
        int i = fieldIndex(x, z);
        if (top != fieldTop[i] || ground != fieldGround[i] || blockAt(x, top, z) != fieldTopId[i] || blockAt(x, ground, z) != fieldGroundId[i]) errors++;
        if (fieldTopId[i] == WATER) water++;
        if (top > ground) overlay++;
    }

    uint32_t mips[85];
    start = now();
    for (int cz = 0; cz < WC; cz++) for (int cx = 0; cx < WC; cx++) {
        double t = now(); colorize(cx, cz, mips); samples[cx + cz * WC] = (now() - t) * 1e6;
    }
    double colorTotal = (now() - start) * 1e3, colorMedian = median(samples, WC * WC), colorP95 = percentile(samples, WC * WC, 0.95);

    uint16_t *image = malloc(WB * H * 2), *reference = malloc(WB * H * 2);
    int16_t *depths = malloc(WB * H * 2), *referenceDepths = malloc(WB * H * 2);
    memset(image, 0, WB * H * 2); memset(reference, 0, WB * H * 2);
    memset(depths, 0xff, WB * H * 2); memset(referenceDepths, 0xff, WB * H * 2);
    double xy[64], zy[64];
    for (int i = 0; i < 64; i++) {
        double t = now(); sliceXY(0, 37 + i * 15, image); xy[i] = (now() - t) * 1e3;
        t = now(); sliceZY(11 + i * 15, 0, reference); zy[i] = (now() - t) * 1e3;
    }
    sliceXY(0, 517, image);
    for (int x = 0; x < WB; x++) for (int y = 0; y < H; y++) if (image[x + (H - 1 - y) * WB] != blockAt(x, y, 517)) errors++;
    sliceZY(517, 0, image);
    for (int z = 0; z < WB; z++) for (int y = 0; y < H; y++) if (image[z + (H - 1 - y) * WB] != blockAt(517, y, z)) errors++;
    double xyMedian = median(xy, 64), xyMax = xy[63], zyMedian = median(zy, 64), zyMax = zy[63];

    double north[9], east[9];
    long tests = 0, visits = 0, hits = 0;
    for (int run = 0; run < 9; run++) {
        memset(image, 0, WB * H * 2); memset(depths, 0xff, WB * H * 2);
        projectionTests = projectionVisits = 0;
        double t = now();
        projectNorth(0, 0, WB, image, depths, 0);
        north[run] = (now() - t) * 1e3;
        tests = projectionTests; visits = projectionVisits;
    }
    for (int i = 0; i < WB * H; i++) if (depths[i] >= 0) hits++;
    memset(reference, 0, WB * H * 2); memset(referenceDepths, 0xff, WB * H * 2);
    start = now();
    projectionNaive(0, 0, 0, reference, referenceDepths);
    double naive = (now() - start) * 1e3;
    for (int i = 0; i < WB * H; i++) if (image[i] != reference[i] || depths[i] != referenceDepths[i]) errors++;

    for (int run = 0; run < 9; run++) {
        memset(image, 0, WB * H * 2); memset(depths, 0xff, WB * H * 2);
        double t = now();
        projectEast(0, 0, WB, image, depths, 0);
        east[run] = (now() - t) * 1e3;
    }
    memset(reference, 0, WB * H * 2); memset(referenceDepths, 0xff, WB * H * 2);
    projectionNaive(0, 0, 1, reference, referenceDepths);
    for (int i = 0; i < WB * H; i++) if (image[i] != reference[i] || depths[i] != referenceDepths[i]) errors++;
    double northMedian = median(north, 9), northMax = north[8], eastMedian = median(east, 9), eastMax = east[8];

    double strip[64], stripEast[64];
    for (int i = 0; i < 64; i++) {
        double t = now(); projectNorth(i * 16, 0, 16, image, depths, i * 16); strip[i] = (now() - t) * 1e6;
        t = now(); projectEast(0, i * 16, 16, image, depths, i * 16); stripEast[i] = (now() - t) * 1e6;
    }
    double stripMedian = median(strip, 64), stripMax = strip[63], stripEastMedian = median(stripEast, 64), stripEastMax = stripEast[63];

    double cameraPlane[16];
    for (int run = 0; run < 16; run++) {
        double t = now();
        projectNorth(0, 64 * run, WB, image, depths, 0);
        cameraPlane[run] = (now() - t) * 1e3;
    }
    double planeMedian = median(cameraPlane, 16), planeMax = cameraPlane[15];

    Chunk saved = *chunkAt(0, 0);
    uint16_t worstDense[4096];
    for (int sy = 0; sy < NS; sy++) {
        for (int i = 0; i < 4096; i++) worstDense[i] = sy == 0 && i < 256 ? STONE : (i & 1 ? WATER : LEAVES);
        buildSection(&chunkAt(0, 0)->s[sy], worstDense);
    }
    double worst[32];
    for (int i = 0; i < 32; i++) { double t = now(); summarize(0, 0); worst[i] = (now() - t) * 1e6; }
    double worstMedian = median(worst, 32);
    *chunkAt(0, 0) = saved;
    summarize(0, 0);

    double clears[64];
    for (int i = 0; i < 64; i++) { double t = now(); clearStrip(i, 0, 0); clearStrip(0, i, 1); clears[i] = (now() - t) * 1e6; }
    double clearMedian = median(clears, 64);

    printf("{\n");
    printf("  \"window\": {\"chunks\": %d, \"blocks\": %d, \"height\": %d},\n", WC, WB, H);
    printf("  \"world\": {\"generation_s\": %.2f, \"mixed_sections\": %d, \"uniform_sections\": %d, \"palette_mean\": %.1f, \"palette_max\": %d, \"water_columns_percent\": %.1f, \"overlay_columns_percent\": %.1f},\n",
           generation, mixed, uniform, (double)paletteTotal / mixed, paletteMax, water * 100.0 / ((WB / 3 + 1) * (WB / 3 + 1)), overlay * 100.0 / ((WB / 3 + 1) * (WB / 3 + 1)));
    printf("  \"packed_volume_mib\": %.1f, \"packed_bytes_per_chunk\": %.0f, \"column_field_mib\": %.1f,\n", packedBytes / 1048576.0, (double)packedBytes / (WC * WC), WB * WB * 8 / 1048576.0);
    printf("  \"pack_us_per_mixed_section\": %.2f, \"pack_us_per_chunk\": %.1f,\n", packSeconds * 1e6 / mixed, packSeconds * 1e6 / (WC * WC));
    printf("  \"summarize_chunk_us\": {\"median\": %.1f, \"p95\": %.1f, \"max\": %.1f}, \"summarize_window_ms\": %.1f,\n", summarizeMedian, summarizeP95, summarizeMax, summarizeTotal);
    printf("  \"summarize_worst_case_chunk_us\": %.1f,\n", worstMedian);
    printf("  \"colorize_chunk_us\": {\"median\": %.1f, \"p95\": %.1f}, \"colorize_window_ms\": %.1f,\n", colorMedian, colorP95, colorTotal);
    printf("  \"slice_xy_ms\": {\"median\": %.3f, \"max\": %.3f}, \"slice_zy_ms\": {\"median\": %.3f, \"max\": %.3f},\n", xyMedian, xyMax, zyMedian, zyMax);
    printf("  \"projection_north_ms\": {\"median\": %.2f, \"max\": %.2f}, \"projection_east_ms\": {\"median\": %.2f, \"max\": %.2f},\n", northMedian, northMax, eastMedian, eastMax);
    printf("  \"projection_other_depth_origins_ms\": {\"median\": %.2f, \"max\": %.2f}, \"projection_per_ray_scan_ms\": %.1f,\n", planeMedian, planeMax, naive);
    printf("  \"projection_work\": {\"pixels\": %d, \"hits\": %ld, \"voxel_tests\": %ld, \"column_visits\": %ld},\n", WB * H, hits, tests, visits);
    printf("  \"projection_strip_16_columns_us\": {\"north_median\": %.1f, \"north_max\": %.1f, \"east_median\": %.1f, \"east_max\": %.1f},\n", stripMedian, stripMax, stripEastMedian, stripEastMax);
    printf("  \"scroll_clear_two_strips_us\": %.1f,\n", clearMedian);
    printf("  \"oracle_mismatches\": %ld\n}\n", errors);
    return errors != 0;
}
