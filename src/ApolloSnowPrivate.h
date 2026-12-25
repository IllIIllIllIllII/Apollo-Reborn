#import <UIKit/UIKit.h>

// Shared between ApolloSnow.m (snowfall, snow caps) and ApolloSnowDrift.m
// (the drift of snow on the tab bar, a snow cap that snow lands on and a
// finger knocks off).

NS_ASSUME_NONNULL_BEGIN

// Extra room above the mound, so the highest lumps stay inside the cap's
// bounds (the gradient fill only covers the bounds).
static const CGFloat kApolloSnowCapHeadroom = 3.0;

@interface ApolloSnowCapView : UIView
- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius rise:(CGFloat)rise inset:(CGFloat)inset seed:(uint32_t)seed;
- (void)apollo_setTarget:(nullable UIView *)target;
- (nullable UIView *)apollo_target;
- (CGFloat)apollo_rise;
- (CGFloat)apollo_inset;
- (CGFloat)apollo_hang;
- (void)apollo_setHang:(CGFloat)hang;
- (uint32_t)apollo_seed;

// For a subclass that draws its own snow.
// The target's corner radius now (a capsule's follows its size).
- (CGFloat)apollo_currentCornerRadius;
// The outline for a size; called whenever the size, radius or (after
// apollo_rebuildPath) anything else changes.
- (UIBezierPath *)apollo_pathForSize:(CGSize)size radius:(CGFloat)radius;
// The fill the outline masks: a top-to-bottom gradient, sublayers allowed.
- (CAGradientLayer *)apollo_fillLayer;
// Sets the fill and shadow colors for the current appearance.
- (void)apollo_applyColors;
// Redraws the outline at the current size, without animating.
- (void)apollo_rebuildPath;
// Redraws the outline at the next layout, animating with any resize then.
- (void)apollo_invalidatePath;
@end

// Puts a cap on target as ApolloSnowAddCap does: inside it, sized by
// autoresizing, when container is target; else pinned to it with Auto Layout.
void ApolloSnowAttachCap(ApolloSnowCapView *cap, UIView *target, UIView *container);

@protocol ApolloSnowTicking <NSObject>
- (void)apollo_tick:(CADisplayLink *)link;
@end

// A display link on the main run loop, at up to 60 frames a second, that
// calls owner's apollo_tick: without keeping it alive.
CADisplayLink *ApolloSnowMakeDisplayLink(id<ApolloSnowTicking> owner);

@class ApolloSnowDriftView;

// The drifts in a window that snow can reach right now: on screen, not
// hidden or faded out, and not under a presented screen. Each comes with
// where its origin is in `view`'s coordinates.
typedef struct {
    __unsafe_unretained ApolloSnowDriftView *drift;
    CGPoint origin;
} ApolloSnowDriftSpot;
NSInteger ApolloSnowDriftsOpenToSnow(UIView *view, ApolloSnowDriftSpot *spots, NSInteger capacity);

@interface ApolloSnowDriftView : ApolloSnowCapView
// Where a flake falling at x (the drift's coordinates) meets the snow, or NAN
// past its ends.
- (CGFloat)apollo_surfaceYAtX:(CGFloat)x;
// A flake or snowball of `area` square points lands at x.
- (void)apollo_landAtX:(CGFloat)x area:(CGFloat)area;
// A light snowfall adds about `depth` points everywhere.
- (void)apollo_addFineSnow:(CGFloat)depth;
// Whether a touch at point (the drift's coordinates) lands on its snow.
- (BOOL)apollo_snowContainsPoint:(CGPoint)point;
- (void)apollo_touchBeganAt:(CGPoint)point time:(NSTimeInterval)time;
- (void)apollo_touchMovedTo:(CGPoint)point time:(NSTimeInterval)time;
- (void)apollo_touchEnded;
@end

// Something on screen that moves with the phone's tilt: a snowfall view.
@protocol ApolloSnowTiltWatching <NSObject>
// Whether it's on screen and has snow to tilt right now.
- (BOOL)apollo_wantsTilt;
@end

// Keeps the tilt read while `watcher` wants it (held weakly).
void ApolloSnowTiltWatch(id<ApolloSnowTiltWatching> watcher);
// Gravity along view's x axis, -1 (down is to the left) to 1, or 0 while the
// tilt isn't being read.
CGFloat ApolloSnowTiltAlong(UIView *view);

// Throws a snowball from `view`, at a point in its coordinates, through the
// snowfall view over its window that hosts drifts. Nothing happens without one.
void ApolloSnowThrowSnowball(UIView *view, CGPoint point, CGVector velocity, CGFloat radius);

NS_ASSUME_NONNULL_END
