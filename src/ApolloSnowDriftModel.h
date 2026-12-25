#import <CoreGraphics/CoreGraphics.h>

// The snow drift on the tab bar (ApolloSnowDrift), as numbers: how much snow
// sits on each column along the bar's top edge, how it settles, what a finger
// takes from it, and the outline that draws it. CoreGraphics only, so a host
// test can run it (tests/run_snow_drift_tests.sh).
//
// The columns are a fixed count, spread over whatever width the bar has, so
// every outline has the same segments and Core Animation can morph one into
// another (the bar turning into its pill and back).
//
// Coordinates are the drift view's: y grows downward and heights are points
// of snow above the bar's edge.

#ifdef __cplusplus
extern "C" {
#endif

#define APOLLO_SNOW_DRIFT_COLUMNS 64

typedef struct {
    CGFloat x0, x1;      // the bar's left and right edges
    CGFloat top;         // the bar's top edge
    CGFloat radius;      // the bar's corner radius (0 for a square bar)
    CGFloat a, b;        // the first and last column: where the corners get too steep to hold snow
    CGFloat dx;          // column spacing
    CGFloat skirt;       // how far the underside reaches below the edge, so no seam shows
    CGFloat maxHeight;   // the deepest the snow gets
    CGFloat bottom;      // the lowest the ends may drape down a rounded corner
} ApolloSnowDriftGeometry;

typedef struct {
    float height[APOLLO_SNOW_DRIFT_COLUMNS];
    // Snow that has landed but not yet settled in, fed in over a few frames so
    // a flake landing swells the drift rather than popping it.
    float pending[APOLLO_SNOW_DRIFT_COLUMNS];
    // Smooth noise, one value per column: where fine snow piles up faster.
    float lumps[APOLLO_SNOW_DRIFT_COLUMNS];
    uint32_t rng;
    float lumpShift;
} ApolloSnowDriftState;

ApolloSnowDriftGeometry ApolloSnowDriftGeometryMake(CGFloat x0, CGFloat x1, CGFloat top, CGFloat radius, CGFloat maxHeight,
                                                    CGFloat bottom);

// The bar's outline under x: its top edge, curving down over the corners.
CGFloat ApolloSnowDriftGroundY(const ApolloSnowDriftGeometry *g, CGFloat x);

// A random looking drift that averages about `fill` points deep.
void ApolloSnowDriftStateInit(ApolloSnowDriftState *s, uint32_t seed, float fill, float maxHeight);

// A random number in 0..<1 from the drift's own sequence.
CGFloat ApolloSnowDriftRandom(ApolloSnowDriftState *s);

float ApolloSnowDriftMeanHeight(const ApolloSnowDriftState *s);

// The snow's height at x (interpolated between columns, clamped to the ends).
CGFloat ApolloSnowDriftHeightAt(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x);

// Where the snow's surface is above x, or NAN off the columns: where a flake
// falling there lands.
CGFloat ApolloSnowDriftSurfaceY(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x);

// Lands `area` square points of snow around x, spread about `spread` points
// either side. It settles in over the next steps.
void ApolloSnowDriftDeposit(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat area, CGFloat spread);

// A light, even snowfall: about `depth` points over the whole drift, more on
// its lumps, less as it nears its deepest. Lands at once.
void ApolloSnowDriftAddFine(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, float depth);

// Settles the snow for `dt` seconds: pending snow lands, slopes steeper than
// snow holds slide down, and small ripples smooth out. Returns NO once it has
// stopped moving.
BOOL ApolloSnowDriftStep(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat dt);

// A fingertip, a disc at center: clears the snow it covers down to `leave`
// points. Returns the area cleared. `removed`, if given, gets each column's share.
CGFloat ApolloSnowDriftCarve(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGPoint center,
                             CGFloat radius, CGFloat leave, float *removed);

// Pushes `area` of snow ahead of a finger at x moving in `direction` (-1 or
// 1): it rides up into a lip in front of it, a little over the snow there,
// and the rest crumbles away. Returns the part that went off the end.
CGFloat ApolloSnowDriftPush(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat x, CGFloat direction,
                            CGFloat radius, CGFloat area);

// Slides the snow above `leave` points along the bar by `shift` points
// (positive is to the right), all of it together, as a tilt does. What goes
// past an end comes off: its area goes in *offLeft or *offRight.
void ApolloSnowDriftSlide(ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g, CGFloat shift, float leave,
                          CGFloat *offLeft, CGFloat *offRight);

// The drift's outline: the surface across the columns, a rounded end over
// each corner, and the underside along the bar's edge. Always the same
// segments. Caller releases.
CGPathRef ApolloSnowDriftCreatePath(const ApolloSnowDriftState *s, const ApolloSnowDriftGeometry *g);

#ifdef __cplusplus
}
#endif
