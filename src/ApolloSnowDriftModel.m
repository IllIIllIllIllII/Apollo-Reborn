#import "ApolloSnowDriftModel.h"

#include <math.h>
#include <string.h>

#define N APOLLO_SNOW_DRIFT_COLUMNS
#define SD_MIN(a, b) ((a) < (b) ? (a) : (b))
#define SD_MAX(a, b) ((a) > (b) ? (a) : (b))

// The steepest slope (rise over run) snow holds; steeper slides down.
static const float kApolloSnowDriftRepose = 2.4f;
// How far past a fingertip a cut's walls lean back. Their steepest, 1.5 times
// the tallest snow over the wall's whole span (this and half the fingertip),
// stays under the repose.
static const CGFloat kApolloSnowDriftWall = 18.0;
// A rounded end starts its first column where the corner's slope is this
// steep (fraction of the radius in from the end): about 50 degrees.
static const CGFloat kApolloSnowDriftCornerStart = 0.23;

ApolloSnowDriftGeometry ApolloSnowDriftGeometryMake(CGFloat x0, CGFloat x1, CGFloat top, CGFloat radius, CGFloat maxHeight,
                                                    CGFloat bottom) {
    ApolloSnowDriftGeometry g;
    memset(&g, 0, sizeof(g));
    g.x0 = x0;
    g.x1 = SD_MAX(x0, x1);
    g.top = top;
    CGFloat width = g.x1 - g.x0;
    CGFloat r = SD_MAX(0.0, SD_MIN(radius, width / 2.0));
    // A barely rounded corner drapes like a square one.
    g.radius = r < 4.0 ? 0.0 : r;
    CGFloat in = g.radius * kApolloSnowDriftCornerStart;
    g.a = g.x0 + in;
    g.b = g.x1 - in;
    if (g.b - g.a < 2.0) {
        CGFloat mid = (g.x0 + g.x1) / 2.0;
        g.a = mid - 1.0;
        g.b = mid + 1.0;
    }
    g.dx = (g.b - g.a) / (CGFloat)(N - 1);
    g.skirt = 0.8;
    g.maxHeight = SD_MAX(1.0, maxHeight);
    g.bottom = SD_MAX(top + g.skirt, bottom);
    return g;
}

CGFloat ApolloSnowDriftGroundY(const ApolloSnowDriftGeometry *g, CGFloat x) {
    CGFloat r = g->radius;
    if (r <= 0) return g->top;
    CGFloat d;
    if (x < g->x0 + r) {
        d = g->x0 + r - x;
    } else if (x > g->x1 - r) {
        d = x - (g->x1 - r);
    } else {
        return g->top;
    }
    d = SD_MIN(d, r);
    return g->top + r - sqrt(SD_MAX(0.0, r * r - d * d));
}

static inline CGFloat ApolloSnowDriftColumnX(const ApolloSnowDriftGeometry *g, int i) {
    return g->a + g->dx * (CGFloat)i;
}

CGFloat ApolloSnowDriftRandom(ApolloSnowDriftState *s) {
    s->rng = s->rng * 1664525u + 1013904223u;
    return (CGFloat)(s->rng >> 8) / (CGFloat)(1u << 24);
}

void ApolloSnowDriftStateInit(ApolloSnowDriftState *s, uint32_t seed, float fill, float maxHeight) {
    memset(s, 0, sizeof(*s));
    s->rng = seed * 2654435761u + 0x9E3779B9u;
    // Lumps: random values every sixteen columns, eased between, so the snow
    // rises and falls in a few long, low waves along the bar.
    enum { spacing = 16, knots = N / spacing + 3 };
    float lattice[knots];
    for (int k = 0; k < knots; k++) lattice[k] = 0.7f + 0.6f * (float)ApolloSnowDriftRandom(s);
    for (int i = 0; i < N; i++) {
        float t = (float)i / (float)spacing;
        int k = (int)t;
        float f = t - (float)k;
        float ease = (1.0f - cosf(f * (float)M_PI)) * 0.5f;
        s->lumps[i] = lattice[k] * (1.0f - ease) + lattice[k + 1] * ease;
    }
    for (int i = 0; i < N; i++) {
        s->height[i] = fminf(maxHeight, fmaxf(0.0f, fill * s->lumps[i]));
    }
}

float ApolloSnowDriftMeanHeight(const ApolloSnowDriftState *s) {
    float total = 0;
    for (int i = 0; i < N; i++) total += s->height[i] + s->pending[i];
    return total / (float)N;
}

CGFloat ApolloSnowDriftHeightAt(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x) {
    if (g->dx <= 0) return s->height[0];
    CGFloat t = (x - g->a) / g->dx;
    if (t <= 0) return s->height[0];
    if (t >= N - 1) return s->height[N - 1];
    int i = (int)t;
    CGFloat f = t - i;
    return s->height[i] * (1.0 - f) + s->height[i + 1] * f;
}

CGFloat ApolloSnowDriftSurfaceY(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x) {
    if (x < g->a - g->dx * 0.5 || x > g->b + g->dx * 0.5) return NAN;
    return ApolloSnowDriftGroundY(g, x) - ApolloSnowDriftHeightAt(s, g, x);
}

// Spreads `area` as a bump around x over the columns (and past either end,
// where it's lost). Returns the area that fell past the ends.
static CGFloat ApolloSnowDriftSpread(float *into, const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat area, CGFloat spread) {
    if (area <= 0 || g->dx <= 0) return 0;
    CGFloat sigma = SD_MAX(g->dx * 0.75, spread / 2.0);
    int lo = (int)floor((x - 3.0 * sigma - g->a) / g->dx);
    int hi = (int)ceil((x + 3.0 * sigma - g->a) / g->dx);
    CGFloat inside = 0, outside = 0;
    CGFloat weights[N];
    memset(weights, 0, sizeof(weights));
    for (int j = lo; j <= hi; j++) {
        CGFloat d = (ApolloSnowDriftColumnX(g, j) - x) / sigma;
        CGFloat w = exp(-0.5 * d * d);
        if (j < 0 || j >= N) {
            outside += w;
        } else {
            weights[j] = w;
            inside += w;
        }
    }
    CGFloat total = inside + outside;
    if (total <= 0) return area;
    // Each column's share of the area, as height over its width.
    for (int j = SD_MAX(0, lo); j <= SD_MIN(N - 1, hi); j++) {
        into[j] += (float)(area * weights[j] / total / g->dx);
    }
    return area * outside / total;
}

void ApolloSnowDriftDeposit(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat area, CGFloat spread) {
    // Landing on the very end still lands on the drift.
    x = SD_MIN(g->b, SD_MAX(g->a, x));
    CGFloat lost = ApolloSnowDriftSpread(s->pending, g, x, area, spread);
    // The share past the end lands on the last column instead.
    if (lost > 0) {
        int end = x < (g->a + g->b) / 2.0 ? 0 : N - 1;
        s->pending[end] += (float)(lost / g->dx);
    }
}

// One pass of gentle smoothing, keeping the total: a column moves toward the
// average of its neighbours.
static float ApolloSnowDriftSmooth(float *h, float amount) {
    float copy[N];
    memcpy(copy, h, sizeof(copy));
    float moved = 0;
    for (int i = 0; i < N; i++) {
        float left = i > 0 ? copy[i - 1] : copy[i];
        float right = i < N - 1 ? copy[i + 1] : copy[i];
        float change = amount * 0.5f * (left + right - 2.0f * copy[i]);
        h[i] = copy[i] + change;
        moved += fabsf(change);
    }
    return moved;
}

void ApolloSnowDriftAddFine(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, float depth) {
    if (depth <= 0) return;
    float maxHeight = (float)g->maxHeight;
    for (int i = 0; i < N; i++) {
        // Slows as the drift nears its deepest, which follows the lumps a
        // little, so a full drift keeps its gentle waves.
        float deepest = maxHeight * (0.82f + 0.3f * (s->lumps[i] - 0.7f));
        float room = fmaxf(0.0f, 1.0f - s->height[i] / deepest);
        float jitter = 0.7f + 0.6f * (float)ApolloSnowDriftRandom(s);
        s->height[i] = fminf(maxHeight, s->height[i] + depth * s->lumps[i] * jitter * sqrtf(room) * 1.6f);
    }
    // Only a touch of smoothing, so a cut or a heap a finger left stays put
    // while it fills in.
    ApolloSnowDriftSmooth(s->height, 0.04f);
}

BOOL ApolloSnowDriftStep(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat dt) {
    if (dt <= 0) return YES;
    float moved = 0, waiting = 0;
    float maxHeight = (float)g->maxHeight;
    // Landed snow sinks in over about a tenth of a second.
    float feed = (float)SD_MIN(1.0, dt * 9.0);
    for (int i = 0; i < N; i++) {
        float p = s->pending[i];
        if (p <= 0) continue;
        float take = p < 0.004f ? p : p * feed;
        s->height[i] += take;
        s->pending[i] = p - take;
        moved += take;
        waiting += s->pending[i];
    }
    // Slopes steeper than snow holds slide down to the lower side, half the
    // excess each pass, so a cut's walls slump rather than collapse.
    float limit = kApolloSnowDriftRepose * (float)g->dx;
    float rate = (float)SD_MIN(1.0, dt * 16.0);
    for (int pass = 0; pass < 2; pass++) {
        for (int i = 0; i < N - 1; i++) {
            float diff = s->height[i] - s->height[i + 1];
            float excess = fabsf(diff) - limit;
            if (excess <= 0) continue;
            float m = excess * 0.5f * rate;
            if (diff > 0) {
                s->height[i] -= m;
                s->height[i + 1] += m;
            } else {
                s->height[i] += m;
                s->height[i + 1] -= m;
            }
            moved += 2.0f * m;
        }
    }
    // Light, so a cut stays a cut.
    moved += ApolloSnowDriftSmooth(s->height, (float)SD_MIN(0.3, dt * 0.12));
    for (int i = 0; i < N; i++) {
        s->height[i] = fminf(maxHeight + 2.0f, fmaxf(0.0f, s->height[i]));
    }
    return moved > 0.02f || waiting > 0.01f;
}

CGFloat ApolloSnowDriftCarve(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGPoint center,
                             CGFloat radius, CGFloat leave, float *removed) {
    if (removed) memset(removed, 0, sizeof(float) * N);
    if (radius <= 0 || g->dx <= 0) return 0;
    CGFloat area = 0;
    // Past the disc the cut's walls lean back in an S, no steeper than snow
    // holds, so they stay put instead of slumping back into it.
    CGFloat inner = radius * 0.5, outer = radius + kApolloSnowDriftWall;
    CGFloat tall = g->maxHeight + 2.0;
    CGFloat deepest = ApolloSnowDriftGroundY(g, SD_MIN(g->b, SD_MAX(g->a, center.x))) - (center.y + radius);
    int lo = SD_MAX(0, (int)floor((center.x - outer - g->a) / g->dx));
    int hi = SD_MIN(N - 1, (int)ceil((center.x + outer - g->a) / g->dx));
    for (int i = lo; i <= hi; i++) {
        CGFloat dx = fabs(ApolloSnowDriftColumnX(g, i) - center.x);
        if (dx >= outer) continue;
        CGFloat t = SD_MIN(1.0, SD_MAX(0.0, (dx - inner) / (outer - inner)));
        CGFloat level = SD_MAX(deepest, leave) + tall * t * t * (3.0 - 2.0 * t);
        if (dx < radius) {
            // The disc's lowest point over this column, as a height above the edge.
            CGFloat bottom = center.y + sqrt(radius * radius - dx * dx);
            level = SD_MIN(level, ApolloSnowDriftGroundY(g, ApolloSnowDriftColumnX(g, i)) - bottom);
        }
        float floorHeight = (float)SD_MAX(level, leave);
        float total = s->height[i] + s->pending[i];
        if (total <= floorHeight) continue;
        float take = total - floorHeight;
        // Not-yet-settled snow goes first.
        float fromPending = fminf(s->pending[i], take);
        s->pending[i] -= fromPending;
        s->height[i] -= take - fromPending;
        if (s->height[i] < 0) s->height[i] = 0;
        CGFloat columnArea = take * g->dx;
        area += columnArea;
        if (removed) removed[i] = (float)columnArea;
    }
    return area;
}

CGFloat ApolloSnowDriftPush(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat direction,
                            CGFloat radius, CGFloat area) {
    if (area <= 0 || g->dx <= 0) return 0;
    CGFloat dir = direction < 0 ? -1.0 : 1.0;
    // A lump just in front of the fingertip.
    CGFloat ahead = x + dir * (radius + 2.0);
    float add[N];
    memset(add, 0, sizeof(add));
    CGFloat spill = ApolloSnowDriftSpread(add, g, ahead, area, radius * 0.9);
    // It rides up into a lip a little over the snow it's pushing into, and
    // the rest crumbles away. That snow is measured past where the lip can
    // reach (Spread's three sigmas and a column), so a long push doesn't
    // stack its own lip higher. At the end there's none: the rest goes off it.
    CGFloat reach = 3.0 * SD_MAX(g->dx * 0.75, radius * 0.45) + g->dx + 1.0;
    CGFloat near = ahead + dir * reach, far = near + dir * radius * 2.5;
    int lo = SD_MAX(0, (int)floor((SD_MIN(near, far) - g->a) / g->dx));
    int hi = SD_MIN(N - 1, (int)ceil((SD_MAX(near, far) - g->a) / g->dx));
    BOOL atEnd = lo > hi;
    float beyond = 0;
    for (int i = lo; i <= hi; i++) beyond = fmaxf(beyond, s->height[i]);
    float limit = fminf((float)g->maxHeight + 2.0f, fmaxf(4.0f, beyond * 1.25f + 1.0f));
    for (int i = 0; i < N; i++) {
        if (add[i] <= 0) continue;
        float h = s->height[i] + add[i];
        float most = atEnd ? s->height[i] : fmaxf(s->height[i], limit);
        if (h > most) {
            if (atEnd) spill += (h - most) * g->dx;
            h = most;
        }
        s->height[i] = h;
    }
    return spill;
}

void ApolloSnowDriftSlide(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat shift, float leave,
                          CGFloat *offLeft, CGFloat *offRight) {
    if (offLeft) *offLeft = 0;
    if (offRight) *offRight = 0;
    if (shift == 0 || g->dx <= 0) return;
    // Only what's above the dusting moves; landed snow moves with it.
    float base[N], moving[N];
    for (int i = 0; i < N; i++) {
        float h = s->height[i] + s->pending[i];
        s->pending[i] = 0;
        base[i] = fminf(h, leave);
        moving[i] = h - base[i];
    }
    // Upwind steps of at most a column each, so none of it skips a column.
    CGFloat columns = shift / g->dx;
    int steps = SD_MAX(1, (int)ceil(fabs(columns)));
    float c = (float)fabs(columns / steps);
    BOOL right = shift > 0;
    CGFloat lost = 0;
    for (int step = 0; step < steps; step++) {
        if (right) {
            lost += moving[N - 1] * c;
            for (int i = N - 1; i > 0; i--) moving[i] += moving[i - 1] * c - moving[i] * c;
            moving[0] -= moving[0] * c;
        } else {
            lost += moving[0] * c;
            for (int i = 0; i < N - 1; i++) moving[i] += moving[i + 1] * c - moving[i] * c;
            moving[N - 1] -= moving[N - 1] * c;
        }
    }
    for (int i = 0; i < N; i++) s->height[i] = base[i] + fmaxf(0.0f, moving[i]);
    CGFloat *off = right ? offRight : offLeft;
    if (off) *off = lost * g->dx;
}

// Out of the bar, square to its outline at x: straight up along the top, tilted
// out over a rounded corner.
static CGPoint ApolloSnowDriftNormal(const ApolloSnowDriftGeometry *g, CGFloat x) {
    CGFloat r = g->radius;
    if (r <= 0) return CGPointMake(0, -1);
    CGFloat cx;
    if (x < g->x0 + r) {
        cx = g->x0 + r;
    } else if (x > g->x1 - r) {
        cx = g->x1 - r;
    } else {
        return CGPointMake(0, -1);
    }
    CGFloat nx = x - cx, ny = ApolloSnowDriftGroundY(g, x) - (g->top + r);
    CGFloat len = sqrt(nx * nx + ny * ny);
    if (len < 0.001) return CGPointMake(0, -1);
    return CGPointMake(nx / len, ny / len);
}

// The bar's outline at x, `offset` points out from it (negative: into it).
static CGPoint ApolloSnowDriftOffsetPoint(const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat offset) {
    CGPoint n = ApolloSnowDriftNormal(g, x);
    CGFloat y = ApolloSnowDriftGroundY(g, x);
    if (g->radius <= 0) {
        // Past a square end, the snow droops a little over the edge.
        if (x < g->x0) y += g->x0 - x;
        if (x > g->x1) y += x - g->x1;
    }
    return CGPointMake(x + n.x * offset, y + n.y * offset);
}

// Where an end of the drift stops: deeper snow drapes further down a rounded
// corner (as far as the view has room for); on a square end it pokes out past
// the edge a little.
static CGFloat ApolloSnowDriftEndX(const ApolloSnowDriftGeometry *g, CGFloat depth, BOOL right) {
    if (g->radius <= 0) {
        CGFloat out = SD_MIN(2.5, depth * 0.25) + 0.5;
        return right ? g->x1 + out : g->x0 - out;
    }
    CGFloat r = g->radius;
    // The round tip hangs below where the snow stops by up to its radius.
    // At most a little over a third of the way down a round end.
    CGFloat drop = SD_MIN(r * 0.38, g->bottom - g->top - (depth + g->skirt) / 2.0 - g->skirt);
    if (drop <= 0) return right ? g->b : g->a;
    CGFloat reach = sqrt(SD_MAX(0.0, r * r - (r - drop) * (r - drop)));
    CGFloat start = right ? g->b : g->a;
    // Never back in over the columns: the outline would double back on itself.
    CGFloat farthest = right ? SD_MAX(start, g->x1 - r + reach) : SD_MIN(start, g->x0 + r - reach);
    CGFloat amount = SD_MIN(1.0, 0.3 + depth / 11.0);
    return start + (farthest - start) * amount;
}

// Points along an end before its rounded tip, as shares of the way out.
enum { kApolloSnowDriftEndPoints = 3, kApolloSnowDriftTipPoints = 3 };
static const CGFloat kApolloSnowDriftEndAlong[kApolloSnowDriftEndPoints] = { 0.35, 0.7, 1.0 };

// One end's outline: the snow wraps on over the corner at its full depth and
// finishes in a round tip. `outer` gets the surface from the last column out
// to the tip's middle and `inner` the underside from the tip back in, both
// listed from the column outward.
static void ApolloSnowDriftEnd(const ApolloSnowDriftGeometry *g, CGFloat depth, BOOL right,
                               CGPoint *outer, CGPoint *inner) {
    enum { E = kApolloSnowDriftEndPoints, T = kApolloSnowDriftTipPoints };
    CGFloat start = right ? g->b : g->a;
    CGFloat end = ApolloSnowDriftEndX(g, depth, right);
    for (int k = 0; k < E; k++) {
        CGFloat x = start + (end - start) * kApolloSnowDriftEndAlong[k];
        outer[k] = ApolloSnowDriftOffsetPoint(g, x, depth);
        inner[k] = ApolloSnowDriftOffsetPoint(g, x, -g->skirt);
    }
    // The tip: half a circle from the surface round to the underside, facing
    // the way the snow was heading.
    CGPoint n = ApolloSnowDriftNormal(g, end);
    CGPoint base = ApolloSnowDriftOffsetPoint(g, end, 0);
    CGFloat step = right ? 0.5 : -0.5;
    CGPoint before = ApolloSnowDriftOffsetPoint(g, end - step, 0);
    CGFloat tx = base.x - before.x, ty = base.y - before.y, tl = sqrt(tx * tx + ty * ty);
    if (tl < 0.0001) {
        tx = right ? 1 : -1;
        ty = 0;
    } else {
        tx /= tl;
        ty /= tl;
    }
    CGFloat radius = (depth + g->skirt) / 2.0;
    CGFloat centerOut = (depth - g->skirt) / 2.0;
    CGPoint center = CGPointMake(base.x + n.x * centerOut, base.y + n.y * centerOut);
    for (int k = 0; k < T; k++) {
        CGFloat phi = M_PI * (CGFloat)(k + 1) / (CGFloat)(T + 1);
        outer[E + k] = CGPointMake(center.x + radius * (n.x * cos(phi) + tx * sin(phi)),
                                   center.y + radius * (n.y * cos(phi) + ty * sin(phi)));
    }
}

CGPathRef ApolloSnowDriftCreatePath(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g) {
    enum { E = kApolloSnowDriftEndPoints, T = kApolloSnowDriftTipPoints, Count = N + 2 * (E + T), Under = N + 2 * E };
    CGPoint leftOuter[E + T], leftInner[E], rightOuter[E + T], rightInner[E];
    ApolloSnowDriftEnd(g, SD_MAX(0.0f, s->height[0]), NO, leftOuter, leftInner);
    ApolloSnowDriftEnd(g, SD_MAX(0.0f, s->height[N - 1]), YES, rightOuter, rightInner);

    // The surface from the left tip to the right one, and the underside back.
    // Depth is measured square to the bar, so the snow keeps its thickness
    // over the corners.
    CGPoint outer[Count], inner[Under];
    int o = 0, u = 0;
    for (int k = E + T - 1; k >= 0; k--) outer[o++] = leftOuter[k];
    for (int i = 0; i < N; i++) {
        outer[o++] = ApolloSnowDriftOffsetPoint(g, ApolloSnowDriftColumnX(g, i), SD_MAX(0.0f, s->height[i]));
    }
    for (int k = 0; k < E + T; k++) outer[o++] = rightOuter[k];
    for (int k = E - 1; k >= 0; k--) inner[u++] = rightInner[k];
    for (int i = N - 1; i >= 0; i--) {
        inner[u++] = ApolloSnowDriftOffsetPoint(g, ApolloSnowDriftColumnX(g, i), -g->skirt);
    }
    for (int k = 0; k < E; k++) inner[u++] = leftInner[k];

    CGMutablePathRef path = CGPathCreateMutable();
    // A Catmull-Rom curve through the surface points.
    CGPathMoveToPoint(path, NULL, outer[0].x, outer[0].y);
    for (int i = 0; i < Count - 1; i++) {
        CGPoint p0 = outer[i > 0 ? i - 1 : 0];
        CGPoint p1 = outer[i];
        CGPoint p2 = outer[i + 1];
        CGPoint p3 = outer[i + 2 < Count ? i + 2 : Count - 1];
        CGPathAddCurveToPoint(path, NULL,
                              p1.x + (p2.x - p0.x) / 6.0, p1.y + (p2.y - p0.y) / 6.0,
                              p2.x - (p3.x - p1.x) / 6.0, p2.y - (p3.y - p1.y) / 6.0,
                              p2.x, p2.y);
    }
    for (int i = 0; i < Under; i++) CGPathAddLineToPoint(path, NULL, inner[i].x, inner[i].y);
    CGPathCloseSubpath(path);
    return path;
}
