// Host tests for ApolloSnowDriftModel: the snow drift's settling, the finger's
// carve and push, and its outline. With SNOW_DRIFT_RENDER_DIR set, also draws
// a few drifts on dark bars as PNGs to look at.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

#import "ApolloSnowDriftModel.h"

static int sFailures = 0;

#define EXPECT(cond, ...) do { \
    if (!(cond)) { \
        sFailures++; \
        fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); \
        fprintf(stderr, __VA_ARGS__); \
        fprintf(stderr, "\n"); \
    } \
} while (0)

static float Volume(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g) {
    float total = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) total += (s->height[i] + s->pending[i]) * (float)g->dx;
    return total;
}

static void Settle(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, int frames) {
    for (int f = 0; f < frames; f++) {
        if (!ApolloSnowDriftStep(s, g, 1.0 / 60.0)) break;
    }
}

static int PathElementCount(CGPathRef path) {
    __block int count = 0;
    CGPathApplyWithBlock(path, ^(__unused const CGPathElement *element) { count++; });
    return count;
}

// Bars as the drift view sees them: 3 pt of overhang each side, the bar's top
// 17 pt down, 16 pt of room below it.
static ApolloSnowDriftGeometry Bar(CGFloat width, CGFloat radius) {
    return ApolloSnowDriftGeometryMake(3, 3 + width, 17, radius, 13, 17 + 15);
}

static void TestSettlingKeepsTheSnow(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 7, 2, 13);
    // A tall spike, well under the clamp.
    s.height[30] = 10;
    float before = Volume(&s, &g);
    Settle(&s, &g, 600);
    float after = Volume(&s, &g);
    EXPECT(fabsf(before - after) < 0.01f * before, "settling lost snow: %.2f -> %.2f", before, after);
    float steepest = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS - 1; i++) {
        steepest = fmaxf(steepest, fabsf(s.height[i] - s.height[i + 1]) / (float)g.dx);
    }
    EXPECT(steepest < 2.5f, "settled slope too steep: %.2f", steepest);
}

static void TestDepositLands(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 7, 0, 13);
    float before = Volume(&s, &g);
    ApolloSnowDriftDeposit(&s, &g, 200, 40, 16);
    Settle(&s, &g, 120);
    float after = Volume(&s, &g);
    EXPECT(fabsf(after - before - 40) < 0.5f, "deposit landed %.2f of 40", after - before);
    // At the very end it still all lands.
    ApolloSnowDriftDeposit(&s, &g, g.b + 20, 30, 16);
    Settle(&s, &g, 120);
    EXPECT(fabsf(Volume(&s, &g) - after - 30) < 0.5f, "end deposit lost snow");
}

static void TestCarveClearsUnderTheFinger(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 3, 9, 13);
    float before = Volume(&s, &g);
    CGFloat x = 180;
    // A fingertip resting on the snow, its center a few points above the edge.
    CGFloat cleared = ApolloSnowDriftCarve(&s, &g, CGPointMake(x, g.top - 4), 12, 0.4, NULL);
    float after = Volume(&s, &g);
    EXPECT(cleared > 50, "carve cleared only %.1f", cleared);
    EXPECT(fabsf((before - after) - (float)cleared) < 0.1f, "carve's area %.2f != volume change %.2f", cleared, before - after);
    EXPECT(ApolloSnowDriftHeightAt(&s, &g, x) < 0.5, "snow left under the finger: %.2f", ApolloSnowDriftHeightAt(&s, &g, x));
    // A finger hovering well above the snow takes nothing.
    CGFloat none = ApolloSnowDriftCarve(&s, &g, CGPointMake(60, g.top - 40), 12, 0.4, NULL);
    EXPECT(none == 0, "a finger above the snow cleared %.2f", none);
}

// A cut stays open while the drift settles: its walls don't slump back in.
static void TestCutStaysOpen(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 5, 8, 13);
    for (int i = 0; i < 400; i++) ApolloSnowDriftAddFine(&s, &g, 0.05f);
    Settle(&s, &g, 120);
    CGFloat x = 180;
    float full = ApolloSnowDriftHeightAt(&s, &g, x);
    ApolloSnowDriftCarve(&s, &g, CGPointMake(x, g.top - full * 0.5 + 8), 12, 1.4, NULL);
    float cut = ApolloSnowDriftHeightAt(&s, &g, x);
    for (int f = 0; f < 180; f++) ApolloSnowDriftStep(&s, &g, 1.0 / 60.0);
    float later = ApolloSnowDriftHeightAt(&s, &g, x);
    EXPECT(full > 8, "drift only %.1f deep", full);
    EXPECT(cut < 2.0f, "cut left %.1f of %.1f", cut, full);
    EXPECT(later < cut + 1.5f, "cut filled from %.1f to %.1f in 3 s", cut, later);
    // The walls lean back: halfway up is well away from the fingertip.
    EXPECT(ApolloSnowDriftHeightAt(&s, &g, x + 14) < full * 0.75f, "wall too steep: %.1f at 14 pt",
           ApolloSnowDriftHeightAt(&s, &g, x + 14));
}

static void TestPushSpillsOffTheEnd(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 3, 2, 13);
    CGFloat spill = ApolloSnowDriftPush(&s, &g, g.b - 4, 1, 12, 60);
    EXPECT(spill > 20, "pushing off the end spilled only %.1f", spill);
    CGFloat kept = ApolloSnowDriftPush(&s, &g, 120, 1, 12, 60);
    EXPECT(kept < 0.5, "pushing mid-bar spilled %.1f", kept);
}

// Pushing into deep snow builds a lip a little over it, not a tower.
static void TestPushBuildsALip(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 3, 8, 13);
    float before = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) before = fmaxf(before, s.height[i]);
    for (int k = 0; k < 20; k++) ApolloSnowDriftPush(&s, &g, 150, 1, 12, 120);
    float after = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) after = fmaxf(after, s.height[i]);
    EXPECT(after <= before * 1.25f + 1.01f, "pushed lip too tall: %.1f over %.1f", after, before);
    EXPECT(after > before, "pushing built no lip: %.1f over %.1f", after, before);
}

// A tilt slides the snow above the dusting along the bar and off the low end,
// keeping every bit of it, and leaves the dusting behind.
static void TestTiltSlidesTheSnowOff(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 9, 8, 13);
    const float leave = 1.4f;
    float moving = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) moving += fmaxf(0, s.height[i] - leave) * (float)g.dx;
    // A short slide: the high end goes bare, nothing comes off the other end yet.
    CGFloat offLeft = 0, offRight = 0, totalLeft = 0, totalRight = 0;
    for (int f = 0; f < 6; f++) {
        ApolloSnowDriftSlide(&s, &g, 5, leave, &offLeft, &offRight);
        totalLeft += offLeft;
        totalRight += offRight;
    }
    EXPECT(s.height[0] < leave + 0.6f, "left end still deep after sliding right: %.2f", s.height[0]);
    EXPECT(totalLeft == 0, "sliding right lost %.1f off the left end", totalLeft);
    // Then all the way: every bit of it goes off the right end.
    for (int f = 0; f < 240; f++) {
        ApolloSnowDriftSlide(&s, &g, 9, leave, &offLeft, &offRight);
        totalLeft += offLeft;
        totalRight += offRight;
    }
    float left = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) {
        left += fmaxf(0, s.height[i] - leave) * (float)g.dx;
        EXPECT(s.height[i] >= leave - 0.01f, "column %d lost its dusting: %.2f", i, s.height[i]);
    }
    EXPECT(left < 0.02f * moving, "%.1f of %.1f still on the bar", left, moving);
    EXPECT(fabs(totalRight + left - moving) < 0.01 * moving, "slide lost snow: %.1f off + %.1f left of %.1f",
           totalRight, left, moving);
    // A slide in one big step moves as far as many small ones.
    ApolloSnowDriftState a, b;
    ApolloSnowDriftStateInit(&a, 4, 8, 13);
    b = a;
    ApolloSnowDriftSlide(&a, &g, -40, leave, &offLeft, &offRight);
    for (int f = 0; f < 8; f++) ApolloSnowDriftSlide(&b, &g, -5, leave, NULL, NULL);
    EXPECT(offRight == 0, "sliding left lost %.1f off the right end", offRight);
    EXPECT(a.height[APOLLO_SNOW_DRIFT_COLUMNS - 1] < leave + 1.0f, "right end still deep after sliding left: %.2f",
           a.height[APOLLO_SNOW_DRIFT_COLUMNS - 1]);
    EXPECT(fabsf(Volume(&a, &g) - Volume(&b, &g)) < 0.02f * Volume(&b, &g), "step size changed the slide");
}

static void TestOutlineKeepsItsShape(void) {
    ApolloSnowDriftGeometry wide = Bar(370, 31), pill = Bar(62, 31), square = Bar(393, 0);
    ApolloSnowDriftState empty, full;
    ApolloSnowDriftStateInit(&empty, 1, 0, 13);
    ApolloSnowDriftStateInit(&full, 2, 12, 13);
    CGPathRef paths[] = {
        ApolloSnowDriftCreatePath(&empty, &wide), ApolloSnowDriftCreatePath(&full, &wide),
        ApolloSnowDriftCreatePath(&full, &pill), ApolloSnowDriftCreatePath(&empty, &square),
    };
    int count = PathElementCount(paths[0]);
    for (int i = 0; i < 4; i++) {
        EXPECT(PathElementCount(paths[i]) == count, "outline %d has %d elements, not %d", i, PathElementCount(paths[i]), count);
        CGRect box = CGPathGetBoundingBox(paths[i]);
        EXPECT(CGRectGetMaxY(box) <= 17 + 15 + 0.01, "outline %d hangs to %.1f", i, CGRectGetMaxY(box));
        EXPECT(CGRectGetMinY(box) >= 17 - 13 - 3, "outline %d rises to %.1f", i, CGRectGetMinY(box));
        CGPathRelease(paths[i]);
    }
}

// The x of each point the surface curve passes through, in order.
static int SurfaceXs(CGPathRef path, CGFloat *xs, int capacity) {
    __block int count = 0;
    CGPathApplyWithBlock(path, ^(const CGPathElement *e) {
        if (count >= capacity) return;
        if (e->type == kCGPathElementMoveToPoint) xs[count++] = e->points[0].x;
        if (e->type == kCGPathElementAddCurveToPoint) xs[count++] = e->points[2].x;
    });
    return count;
}

// Deep snow on a bar with only a little room below its edge: the ends wrap
// outward without doubling back, and stay inside the view.
static void TestDeepSnowEndsGoOutward(void) {
    ApolloSnowDriftGeometry g = ApolloSnowDriftGeometryMake(12, 372, 30, 31, 24, 30 + 16);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 3, 22, 24);
    CGPathRef path = ApolloSnowDriftCreatePath(&s, &g);
    CGFloat xs[128];
    int count = SurfaceXs(path, xs, 128);
    // Left: tip (3), along (3), then the columns; right: columns, along (3), tip (3).
    const int N = APOLLO_SNOW_DRIFT_COLUMNS;
    EXPECT(count == N + 12, "surface has %d points", count);
    for (int k = 3; k < 6; k++) EXPECT(xs[k] <= xs[k + 1] + 0.01, "left end doubles back at %d (%.1f > %.1f)", k, xs[k], xs[k + 1]);
    for (int k = N + 5; k < N + 8; k++) EXPECT(xs[k] <= xs[k + 1] + 0.01, "right end doubles back at %d (%.1f > %.1f)", k, xs[k], xs[k + 1]);
    CGRect box = CGPathGetBoundingBox(path);
    EXPECT(CGRectGetMinX(box) >= 0 && CGRectGetMaxX(box) <= 384, "outline spans %.1f to %.1f", CGRectGetMinX(box), CGRectGetMaxX(box));
    CGPathRelease(path);
}

static void TestFineSnowFillsUpAndStops(void) {
    ApolloSnowDriftGeometry g = Bar(370, 31);
    ApolloSnowDriftState s;
    ApolloSnowDriftStateInit(&s, 5, 0, 13);
    for (int i = 0; i < 4000; i++) ApolloSnowDriftAddFine(&s, &g, 0.05f);
    float deepest = 0;
    for (int i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) deepest = fmaxf(deepest, s.height[i]);
    EXPECT(deepest <= 13.01f, "fine snow piled past the top: %.2f", deepest);
    EXPECT(ApolloSnowDriftMeanHeight(&s) > 8, "fine snow filled only %.2f", ApolloSnowDriftMeanHeight(&s));
}

// MARK: - Pictures

static void Render(NSString *dir, NSString *name, const CGRect *bars, const ApolloSnowDriftState *states,
                   const ApolloSnowDriftGeometry *geometries, int count) {
    const CGFloat scale = 3, width = 420, rowHeight = 70;
    size_t W = (size_t)(width * scale), H = (size_t)(rowHeight * count * scale);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(ctx, 0.1, 0.1, 0.1, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, W, H));
    CGContextScaleCTM(ctx, scale, scale);
    // Flip to UIKit's y-down.
    CGContextTranslateCTM(ctx, 0, rowHeight * count);
    CGContextScaleCTM(ctx, 1, -1);
    for (int i = 0; i < count; i++) {
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 10, rowHeight * i + 6);
        const ApolloSnowDriftGeometry *g = &geometries[i];
        CGRect bar = bars[i];
        CGPathRef barPath = CGPathCreateWithRoundedRect(bar, g->radius, g->radius, NULL);
        CGContextAddPath(ctx, barPath);
        CGContextSetRGBFillColor(ctx, 0.2, 0.2, 0.21, 1);
        CGContextFillPath(ctx);
        CGPathRelease(barPath);
        CGPathRef drift = ApolloSnowDriftCreatePath(&states[i], g);
        CGContextAddPath(ctx, drift);
        CGContextSetRGBFillColor(ctx, 0.89, 0.89, 0.89, 1);
        CGContextFillPath(ctx);
        CGPathRelease(drift);
        CGContextRestoreGState(ctx);
    }
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    NSURL *url = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]];
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dest, image, NULL);
    CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(image);
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    printf("wrote %s\n", url.path.UTF8String);
}

static void RenderPictures(NSString *dir) {
    enum { kCount = 7 };
    ApolloSnowDriftGeometry g[kCount];
    ApolloSnowDriftState s[kCount];
    CGRect bars[kCount];
    CGFloat widths[kCount] = { 370, 370, 370, 370, 62, 393, 56 };
    CGFloat radii[kCount] = { 31, 31, 31, 31, 31, 0, 28 };
    for (int i = 0; i < kCount; i++) {
        g[i] = Bar(widths[i], radii[i]);
        bars[i] = CGRectMake(3, 17, widths[i], radii[i] > 0 ? radii[i] * 2 : 49);
    }
    // 0: freshly made. 1: a minute of snow. 2: snowed on, then a slow drag
    // pushed half of it off the right end. 3: a quick swipe through the middle.
    // 4: the pill. 5: the classic bar. 6: the Duo rail's top.
    ApolloSnowDriftStateInit(&s[0], 1225, 6, 13);
    ApolloSnowDriftStateInit(&s[1], 1225, 6, 13);
    for (int i = 0; i < 240; i++) ApolloSnowDriftAddFine(&s[1], &g[1], 0.05f);
    s[2] = s[1];
    CGFloat carry = 0;
    for (CGFloat x = 60; x < 400; x += 4) {
        carry += ApolloSnowDriftCarve(&s[2], &g[2], CGPointMake(x, g[2].top - 5), 12, 0.4, NULL);
        ApolloSnowDriftPush(&s[2], &g[2], x, 1, 12, carry);
        carry = 0;
        ApolloSnowDriftStep(&s[2], &g[2], 1.0 / 120.0);
    }
    Settle(&s[2], &g[2], 30);
    s[3] = s[1];
    for (CGFloat x = 150; x < 260; x += 5) ApolloSnowDriftCarve(&s[3], &g[3], CGPointMake(x, g[3].top - 6), 12, 0.4, NULL);
    Settle(&s[3], &g[3], 20);
    ApolloSnowDriftStateInit(&s[4], 1225, 9, 13);
    ApolloSnowDriftStateInit(&s[5], 1225, 9, 13);
    ApolloSnowDriftStateInit(&s[6], 1225, 9, 13);
    for (int i = 0; i < kCount; i++) Settle(&s[i], &g[i], 60);
    Render(dir, @"snow-drifts.png", bars, s, g, kCount);
}

int main(void) {
    @autoreleasepool {
        TestSettlingKeepsTheSnow();
        TestDepositLands();
        TestCarveClearsUnderTheFinger();
        TestCutStaysOpen();
        TestPushSpillsOffTheEnd();
        TestPushBuildsALip();
        TestTiltSlidesTheSnowOff();
        TestOutlineKeepsItsShape();
        TestFineSnowFillsUpAndStops();
        TestDeepSnowEndsGoOutward();
        const char *dir = getenv("SNOW_DRIFT_RENDER_DIR");
        if (dir && *dir) RenderPictures(@(dir));
        if (sFailures) {
            fprintf(stderr, "%d snow drift test(s) failed\n", sFailures);
            return 1;
        }
        printf("snow drift tests passed\n");
    }
    return 0;
}
