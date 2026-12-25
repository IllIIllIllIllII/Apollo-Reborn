// ApolloSnowDrift — the snow on the tab bar for Holiday Snow: a snow cap whose
// snow piles up as flakes land on it, settles, and gets pushed along or
// knocked off by a finger.
//
// The numbers live in ApolloSnowDriftModel (a depth per column along the
// bar's top edge); this view draws them with the snow cap's fill and
// shadow, plus a fine grain. ApolloSnow's snowfall view lands flakes on it,
// feeds it fine snow, shows the snowballs it throws and hands it the touches
// on its snow. A shared display link settles every drift that's moving and
// stops once they've all come to rest.
//
// A finger clears the snow it passes through down to a dusting, rides a lip
// of it along ahead and knocks a few snowballs up off the cut; they land on
// any drift they come down on and fall past the rest. A slow drag keeps more
// of the lip. Tilting the phone slides the snow along the bar, all of it
// together, and off the low end in clumps.

#import <CoreMotion/CoreMotion.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

#import "ApolloCommon.h"
#import "ApolloSnow.h"
#import "ApolloSnowDriftModel.h"
#import "ApolloSnowPrivate.h"

// How deep the snow gets on a wide bar; a narrow pill or rail holds less.
static const CGFloat kApolloSnowDriftMaxDepth = 24.0;
static const CGFloat kApolloSnowDriftMinDepth = 8.0;
// Room above the bar's edge for the deepest snow (plus the cap's headroom).
static const CGFloat kApolloSnowDriftRise = kApolloSnowDriftMaxDepth + 3.0;
// How far it can drape down the bar's rounded ends, and out past them.
static const CGFloat kApolloSnowDriftHang = 26.0;
static const CGFloat kApolloSnowDriftInset = 12.0;
// The light covering a drift starts with and fills back to on its own (less
// on a pill, which holds less).
static const CGFloat kApolloSnowDriftCovering = 8.0;
// A fingertip, as far as the snow can tell.
static const CGFloat kApolloSnowDriftTouchRadius = 12.0;
// A finger scoops this far below where it touches, so one pass through the
// snow clears it down to the bar.
static const CGFloat kApolloSnowDriftScoop = 8.0;
// What a fingertip or a slide leaves behind: a dusting along the bar's edge.
static const CGFloat kApolloSnowDriftDusting = 1.4;
// A finger slower than this keeps the snow it moves in its lip; faster keeps
// less of it (points per second).
static const CGFloat kApolloSnowDriftPushSpeed = 120.0;
static const CGFloat kApolloSnowDriftFlingSpeed = 650.0;
// The share of what a slow finger moves that its lip keeps.
static const CGFloat kApolloSnowDriftLipShare = 0.35;
// Snow a finger clears for each snowball it knocks up, in square points.
static const CGFloat kApolloSnowDriftAreaPerBall = 280.0;
// Tilt is gravity along the bar, 0 level to 1 on end. Snow breaks loose past
// the first and keeps sliding while over the second, speeding up by the
// excess times the acceleration (points per second squared); under it,
// friction stops it.
static const CGFloat kApolloSnowDriftTiltBreak = 0.3;
static const CGFloat kApolloSnowDriftTiltHold = 0.18;
static const CGFloat kApolloSnowDriftSlideAccel = 1900.0;
static const CGFloat kApolloSnowDriftSlideFriction = 800.0;
static const CGFloat kApolloSnowDriftSlideStart = 110.0;
static const CGFloat kApolloSnowDriftSlideMax = 650.0;
// Snow off an end, in square points, for each clump that falls (most of it
// goes as powder: a clump for every bit would be a cloud).
static const CGFloat kApolloSnowDriftAreaPerClump = 60.0;

@interface ApolloSnowDriftView ()
- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius seed:(uint32_t)seed mirror:(BOOL)mirror;
- (BOOL)apollo_isMirror;
- (const ApolloSnowDriftState *)apollo_state;
- (BOOL)apollo_step:(CGFloat)dt;
- (BOOL)apollo_isOpenToSnowIn:(UIWindow *)window now:(CFTimeInterval)now;
- (void)apollo_tiltChecked:(CGFloat)tilt;
@end

// The drifts snow can land on, weak.
static NSHashTable<ApolloSnowDriftView *> *sApolloSnowDrifts;

// MARK: - Tilt

#if APOLLO_SIM_BUILD
// The simulator has no motion: the debug bridge's "snowtilt" sets one.
static CGFloat sApolloSnowDebugTilt = NAN;
#endif

// Which way down is, for the drifts and the snowfall on screen. Its own
// motion manager: Badge Book's belongs to its cards, and a card covers the
// bar and the snow, so the two never run at once. Runs only while a drift
// snow can reach or falling snow is on screen and the app is active, and not
// with Reduce Motion or Low Power Mode on. A timer looks for a tilt (rarely
// while there can't be one); a sliding drift and the falling flakes read it
// every frame.
@interface ApolloSnowTilt : NSObject
+ (instancetype)shared;
- (void)driftAppeared;
- (void)apollo_pollEvery:(NSTimeInterval)interval;
- (void)watch:(id<ApolloSnowTiltWatching>)watcher;
// Gravity along view's x axis, -1 (down is to the left) to 1.
- (CGFloat)tiltAlong:(UIView *)view;
- (NSString *)apollo_describeGravityFor:(UIView *)view;
@end

@implementation ApolloSnowTilt {
    CMMotionManager *_motion;
    NSTimer *_poll;
    BOOL _allowed;
    NSHashTable<id<ApolloSnowTiltWatching>> *_watchers;
}

+ (instancetype)shared {
    static ApolloSnowTilt *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [ApolloSnowTilt new]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(apollo_stopMotion)
                                                   name:UIApplicationWillResignActiveNotification object:nil];
    }
    return self;
}

- (void)driftAppeared {
    if (!_poll) [self apollo_pollEvery:0.1];
}

- (void)apollo_pollEvery:(NSTimeInterval)interval {
    if (_poll && fabs(_poll.timeInterval - interval) < 0.001) return;
    [_poll invalidate];
    __weak ApolloSnowTilt *weakSelf = self;
    _poll = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf apollo_poll];
    }];
    _poll.tolerance = interval * 0.3;
    // Common modes, so it keeps looking while a feed scrolls.
    [NSRunLoop.mainRunLoop addTimer:_poll forMode:NSRunLoopCommonModes];
}

- (void)apollo_stopMotion {
    _allowed = NO;
    if (_motion.isDeviceMotionActive) [_motion stopDeviceMotionUpdates];
}

- (void)watch:(id<ApolloSnowTiltWatching>)watcher {
    if (!_watchers) _watchers = [NSHashTable weakObjectsHashTable];
    [_watchers addObject:watcher];
    [self driftAppeared];
}

- (void)apollo_poll {
    BOOL anyShown = NO;
    NSMutableArray<ApolloSnowDriftView *> *open = [NSMutableArray array];
    CFTimeInterval now = CACurrentMediaTime();
    for (ApolloSnowDriftView *drift in sApolloSnowDrifts) {
        UIWindow *window = drift.window;
        if (!window) continue;
        anyShown = YES;
        if ([drift apollo_isOpenToSnowIn:window now:now]) [open addObject:drift];
    }
    BOOL snowing = NO;
    for (id<ApolloSnowTiltWatching> watcher in _watchers) {
        if ([watcher apollo_wantsTilt]) snowing = YES;
    }
    anyShown = anyShown || snowing;
    if (!anyShown) {
        [self apollo_stopMotion];
        [_poll invalidate];
        _poll = nil;
        return;
    }
    if (!_motion) _motion = [CMMotionManager new];
    BOOL sensed = _motion.isDeviceMotionAvailable;
#if APOLLO_SIM_BUILD
    sensed = sensed || !isnan(sApolloSnowDebugTilt);
#endif
    BOOL allowed = sensed && (open.count || snowing) &&
                   UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
                   !UIAccessibilityIsReduceMotionEnabled() && !NSProcessInfo.processInfo.isLowPowerModeEnabled;
    if (!allowed) {
        [self apollo_stopMotion];
        [self apollo_pollEvery:0.5];
        return;
    }
    _allowed = YES;
    [self apollo_pollEvery:0.1];
    if (_motion.isDeviceMotionAvailable && !_motion.isDeviceMotionActive) {
        _motion.deviceMotionUpdateInterval = 1.0 / 30.0;
        [_motion startDeviceMotionUpdates];
    }
    for (ApolloSnowDriftView *drift in open) [drift apollo_tiltChecked:[self tiltAlong:drift]];
}

// The unfolded Duo's inner panel. Core Motion's frame stays the one the
// cover display shows upright, and the panel shows that frame in landscape:
// the panel's own portrait has the frame's x pointing up it.
static BOOL ApolloSnowScreenIsDuoPanel(UIScreen *screen) {
    if (!ApolloDeviceIsDuo()) return NO;
    CGSize size = screen.fixedCoordinateSpace.bounds.size;
    return MIN(size.width, size.height) >= 600.0;
}

// Which way down is in the screen's fixed (portrait, y down) space.
static CGPoint ApolloSnowGravityOnScreen(UIScreen *screen, CMAcceleration g) {
    // Core Motion's x is to the right and y up with the phone held upright.
    if (!ApolloSnowScreenIsDuoPanel(screen)) return CGPointMake(g.x, -g.y);
    // The panel's right is the frame's -y, and its down the frame's -x.
    return CGPointMake(-g.y, -g.x);
}

- (CGFloat)tiltAlong:(UIView *)view {
#if APOLLO_SIM_BUILD
    if (!isnan(sApolloSnowDebugTilt)) return sApolloSnowDebugTilt;
#endif
    UIScreen *screen = view.window.screen;
    CMDeviceMotion *motion = _allowed ? _motion.deviceMotion : nil;
    if (!motion || !screen) return 0;
    // Turned into the view's space, it follows the interface's rotation.
    CGPoint g = ApolloSnowGravityOnScreen(screen, motion.gravity);
    id<UICoordinateSpace> fixed = screen.fixedCoordinateSpace;
    CGPoint origin = [fixed convertPoint:CGPointZero toCoordinateSpace:view];
    CGPoint down = [fixed convertPoint:CGPointMake(g.x * 100.0, g.y * 100.0) toCoordinateSpace:view];
    return MIN(1.0, MAX(-1.0, (down.x - origin.x) / 100.0));
}

// For the log: the raw gravity and how it was read.
- (NSString *)apollo_describeGravityFor:(UIView *)view {
    CMDeviceMotion *motion = _allowed ? _motion.deviceMotion : nil;
    if (!motion) return @"no motion";
    CMAcceleration g = motion.gravity;
    return [NSString stringWithFormat:@"gravity %.2f, %.2f, %.2f, %@ axes", g.x, g.y, g.z,
            ApolloSnowScreenIsDuoPanel(view.window.screen) ? @"Duo panel" : @"phone"];
}

@end

void ApolloSnowTiltWatch(id<ApolloSnowTiltWatching> watcher) {
    if (watcher) [ApolloSnowTilt.shared watch:watcher];
}

CGFloat ApolloSnowTiltAlong(UIView *view) {
    return [ApolloSnowTilt.shared tiltAlong:view];
}

#if APOLLO_SIM_BUILD
void ApolloSnowDebugSetTilt(double tilt) {
    sApolloSnowDebugTilt = tilt;
    ApolloLog(@"[Snow] Debug tilt %@", isnan(tilt) ? @"off" : [NSString stringWithFormat:@"%.2f", tilt]);
    // The poll hands it to the drifts snow can reach, as it would a real tilt.
    [ApolloSnowTilt.shared apollo_pollEvery:0.1];
}
#endif

// MARK: - Settling

@interface ApolloSnowDriftTicker : NSObject <ApolloSnowTicking>
+ (instancetype)shared;
- (void)wake:(ApolloSnowDriftView *)drift;
@end

@implementation ApolloSnowDriftTicker {
    CADisplayLink *_link;
    NSHashTable<ApolloSnowDriftView *> *_moving;
    CFTimeInterval _lastTick;
}

+ (instancetype)shared {
    static ApolloSnowDriftTicker *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [ApolloSnowDriftTicker new]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) _moving = [NSHashTable weakObjectsHashTable];
    return self;
}

- (void)wake:(ApolloSnowDriftView *)drift {
    if (!drift.window) return;
    [_moving addObject:drift];
    if (!_link) _link = ApolloSnowMakeDisplayLink(self);
    if (_link.paused) _lastTick = 0;
    _link.paused = NO;
}

- (void)apollo_tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    CGFloat dt = _lastTick > 0 ? (CGFloat)(now - _lastTick) : (CGFloat)1.0 / 60.0;
    _lastTick = now;
    dt = MIN(MAX(dt, 0.0), 0.05);
    for (ApolloSnowDriftView *drift in _moving.allObjects) {
        if (![drift apollo_step:dt]) [_moving removeObject:drift];
    }
    if (!_moving.count) {
        _link.paused = YES;
        _lastTick = 0;
    }
}

@end

// MARK: - Grain

// Fine specks over the fill, so the snow reads as packed snow rather than paint.
static CGColorRef ApolloSnowDriftGrain(BOOL dark) {
    static UIColor *darkGrain, *lightGrain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger tint = 0; tint < 2; tint++) {
            CGFloat scale = UIScreen.mainScreen.scale;
            size_t side = (size_t)(128.0 * scale);
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(NULL, side, side, 8, 0, space,
                                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(space);
            if (!ctx) continue;
            CGFloat r = tint == 0 ? 0.40 : 0.34, g = tint == 0 ? 0.41 : 0.45, b = tint == 0 ? 0.45 : 0.62;
            // The high bits: an LCG's low bits repeat, which lines the specks up in rows.
            __block uint32_t state = 0xC0FFEEu + (uint32_t)tint;
            CGFloat (^random)(void) = ^CGFloat {
                state = state * 1664525u + 1013904223u;
                return (CGFloat)(state >> 8) / (CGFloat)(1u << 24);
            };
            CGFloat extent = (CGFloat)side;
            // Soft blotches, then specks of a few sizes, some in loose clusters.
            for (size_t i = 0; i < side * side / 300; i++) {
                CGFloat size = (2.0 + 5.0 * random()) * scale;
                CGContextSetRGBFillColor(ctx, r, g, b, 0.01 + 0.018 * random());
                CGContextFillEllipseInRect(ctx, CGRectMake(random() * extent, random() * extent, size, size * (0.6 + 0.4 * random())));
            }
            for (size_t i = 0; i < side * side / 14; i++) {
                CGFloat x = random() * extent, y = random() * extent;
                NSInteger cluster = random() < 0.2 ? 3 : 1;
                for (NSInteger c = 0; c < cluster; c++) {
                    CGFloat strength = random();
                    CGFloat size = strength > 0.85 ? 2.2 : (strength > 0.5 ? 1.5 : 1.0);
                    CGContextSetRGBFillColor(ctx, r, g, b, 0.05 + 0.2 * strength);
                    CGContextFillEllipseInRect(ctx, CGRectMake(x + (random() - 0.5) * 4.0, y + (random() - 0.5) * 4.0, size, size));
                }
            }
            CGImageRef image = CGBitmapContextCreateImage(ctx);
            CGContextRelease(ctx);
            UIImage *tile = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
            CGImageRelease(image);
            UIColor *pattern = [UIColor colorWithPatternImage:tile];
            if (tint == 0) darkGrain = pattern; else lightGrain = pattern;
        }
    });
    return (dark ? darkGrain : lightGrain).CGColor;
}

// MARK: - The drift

@implementation ApolloSnowDriftView {
    ApolloSnowDriftState _state;
    BOOL _mirror;
    BOOL _fitted;
    CALayer *_grain;
    // When a snowfall last fed it: while one does, it doesn't fill back on its own.
    CFTimeInterval _lastFed;
    BOOL _refillQueued;
    // Whether snow can reach it, looked at a few times a second.
    CFTimeInterval _openCheckedAt;
    BOOL _open;
    BOOL _touching;
    CGPoint _touchPoint;
    NSTimeInterval _touchTime;
    CGVector _touchVelocity;
    // This touch so far, for the log: snow it cleared, flung and pushed off an end.
    CGFloat _touchCleared, _touchFlung, _touchSpilled;
    CGFloat _touchFastest;
    // Cleared snow not yet knocked up as a snowball, and snow pushed off an
    // end not yet fallen as a clump.
    CGFloat _ballDebt, _spillDebt;
    // Sliding with a tilt: how fast (points per second, positive to the
    // right), what has gone off each end and not yet fallen as a clump, and
    // what has gone off in all, for the log.
    BOOL _sliding;
    CGFloat _slideVelocity;
    CGFloat _slideDebt[2];
    CGFloat _slideLost;
}

- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius seed:(uint32_t)seed mirror:(BOOL)mirror {
    self = [super initWithCornerRadius:cornerRadius rise:kApolloSnowDriftRise inset:kApolloSnowDriftInset seed:seed];
    if (self) {
        _mirror = mirror;
        [self apollo_setHang:kApolloSnowDriftHang];
        ApolloSnowDriftStateInit(&_state, seed, mirror ? 0.0f : (float)kApolloSnowDriftCovering,
                                 (float)kApolloSnowDriftMaxDepth);
        if (!mirror) {
            if (!sApolloSnowDrifts) sApolloSnowDrifts = [NSHashTable weakObjectsHashTable];
            [sApolloSnowDrifts addObject:self];
        }
    }
    return self;
}

- (BOOL)apollo_isMirror {
    return _mirror;
}

- (const ApolloSnowDriftState *)apollo_state {
    return &_state;
}

// MARK: Drawing

// A fifth of the target's width, so a pill gets a hat of snow rather than a heap.
static CGFloat ApolloSnowDriftMaxDepthFor(CGFloat width) {
    return MIN(kApolloSnowDriftMaxDepth, MAX(kApolloSnowDriftMinDepth, width * 0.2));
}

- (ApolloSnowDriftGeometry)apollo_geometryForSize:(CGSize)size radius:(CGFloat)radius {
    CGFloat inset = [self apollo_inset];
    CGFloat top = [self apollo_rise] + kApolloSnowCapHeadroom;
    CGFloat deepest = ApolloSnowDriftMaxDepthFor(size.width - 2.0 * inset);
    return ApolloSnowDriftGeometryMake(inset, size.width - inset, top, radius, deepest, size.height - 0.5);
}

- (float)apollo_covering {
    return (float)MIN(kApolloSnowDriftCovering, [self apollo_geometry].maxHeight * 0.6);
}

- (void)layoutSubviews {
    // A pill holds less snow than the covering a drift starts with; once
    // there's a size to say so, it starts with what it holds.
    if (!_fitted && !_mirror && CGRectGetWidth(self.bounds) - 2.0 * [self apollo_inset] >= 24.0) {
        _fitted = YES;
        float most = [self apollo_covering] * 1.3f;
        for (NSInteger i = 0; i < APOLLO_SNOW_DRIFT_COLUMNS; i++) _state.height[i] = MIN(_state.height[i], most);
    }
    [super layoutSubviews];
    // Layer geometry only; nothing here feeds Auto Layout. Wider than the
    // drift, so a drift shrinking with an animation keeps its grain meanwhile.
    CGRect grain = CGRectMake(0, 0, CGRectGetWidth(self.bounds) + 400.0, CGRectGetHeight(self.bounds));
    if (!CGRectEqualToRect(_grain.frame, grain)) _grain.frame = grain;
}

- (ApolloSnowDriftGeometry)apollo_geometry {
    return [self apollo_geometryForSize:self.bounds.size radius:[self apollo_currentCornerRadius]];
}

// The drift on target, if it has one of its own.
static ApolloSnowDriftView *ApolloSnowDriftOn(UIView *target) {
    for (UIView *sub in target.subviews) {
        if ([sub isKindOfClass:ApolloSnowDriftView.class] && ![(ApolloSnowDriftView *)sub apollo_isMirror]) {
            return (ApolloSnowDriftView *)sub;
        }
    }
    return nil;
}

- (const ApolloSnowDriftState *)apollo_shownState {
    if (!_mirror) return &_state;
    ApolloSnowDriftView *source = ApolloSnowDriftOn([self apollo_target]);
    return source ? [source apollo_state] : &_state;
}

- (UIBezierPath *)apollo_pathForSize:(CGSize)size radius:(CGFloat)radius {
    ApolloSnowDriftGeometry g = [self apollo_geometryForSize:size radius:radius];
    CGPathRef path = ApolloSnowDriftCreatePath([self apollo_shownState], &g);
    UIBezierPath *bezier = [UIBezierPath bezierPathWithCGPath:path];
    CGPathRelease(path);
    return bezier;
}

- (void)apollo_setTarget:(UIView *)target {
    BOOL changed = target != [self apollo_target];
    [super apollo_setTarget:target];
    // A mirror shows its new target's snow.
    if (_mirror && changed) [self apollo_invalidatePath];
}

- (void)apollo_applyColors {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CAGradientLayer *fill = [self apollo_fillLayer];
    // Packed snow: a soft light grey in Dark Mode; in Light Mode a cool grey
    // that still stands out from a white bar.
    UIColor *top = dark ? [UIColor colorWithWhite:0.89 alpha:1.0]
                        : [UIColor colorWithRed:0.93 green:0.95 blue:0.98 alpha:1.0];
    UIColor *bottom = dark ? [UIColor colorWithRed:0.83 green:0.84 blue:0.86 alpha:1.0]
                           : [UIColor colorWithRed:0.83 green:0.88 blue:0.94 alpha:1.0];
    fill.colors = @[ (id)top.CGColor, (id)top.CGColor, (id)bottom.CGColor ];
    fill.locations = @[ @0.0, @0.5, @1.0 ];
    if (!_grain) {
        // Sized to the drift as it lays out (a tiled color on a huge layer
        // can cost a backing store that size); the outline masks it with the fill.
        _grain = [CALayer layer];
        _grain.actions = @{ @"backgroundColor": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null };
        [fill addSublayer:_grain];
    }
    _grain.backgroundColor = ApolloSnowDriftGrain(dark);
    // A soft edge so the snow reads against a light page.
    self.layer.shadowColor = (dark ? UIColor.blackColor
                                   : [UIColor colorWithRed:0.20 green:0.28 blue:0.42 alpha:1.0]).CGColor;
    self.layer.shadowOpacity = dark ? 0.35f : 0.28f;
    self.layer.shadowRadius = dark ? 1.2 : 1.6;
}

// MARK: Settling

- (void)apollo_wake {
    if (_mirror) return;
    [ApolloSnowDriftTicker.shared wake:self];
}

- (BOOL)apollo_step:(CGFloat)dt {
    if (!self.window) return NO;
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    if (_sliding) [self apollo_slide:dt geometry:&g];
    BOOL moving = ApolloSnowDriftStep(&_state, &g, dt);
    [self apollo_rebuildPath];
    return moving || _touching || _sliding;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    _openCheckedAt = 0;
    if (!_mirror && self.window) [ApolloSnowTilt.shared driftAppeared];
}

// MARK: Tilt

// Whether there's snow above the dusting to slide.
- (BOOL)apollo_hasLooseSnow {
    return ApolloSnowDriftMeanHeight(&_state) > kApolloSnowDriftDusting + 0.3f;
}

// From the tilt poll: a steep enough tilt starts the snow sliding.
- (void)apollo_tiltChecked:(CGFloat)tilt {
    if (_mirror || _sliding || fabs(tilt) < kApolloSnowDriftTiltBreak || ![self apollo_hasLooseSnow]) return;
    _sliding = YES;
    _slideVelocity = copysign(kApolloSnowDriftSlideStart, tilt);
    _slideLost = 0;
    ApolloLog(@"[Snow] Drift sliding %@ (tilt %.2f; %@)", tilt > 0 ? @"right" : @"left", tilt,
              [ApolloSnowTilt.shared apollo_describeGravityFor:self]);
    [self apollo_wake];
}

- (void)apollo_slide:(CGFloat)dt geometry:(const ApolloSnowDriftGeometry *)g {
    CGFloat tilt = [ApolloSnowTilt.shared tiltAlong:self];
    CGFloat pull = fabs(tilt) - kApolloSnowDriftTiltHold;
    if (pull > 0) {
        _slideVelocity += copysign(kApolloSnowDriftSlideAccel * pull, tilt) * dt;
    } else {
        CGFloat slow = MIN(fabs(_slideVelocity), kApolloSnowDriftSlideFriction * dt);
        _slideVelocity -= copysign(slow, _slideVelocity);
    }
    _slideVelocity = MIN(kApolloSnowDriftSlideMax, MAX(-kApolloSnowDriftSlideMax, _slideVelocity));
    BOOL resting = fabs(_slideVelocity) < 4.0 && fabs(tilt) < kApolloSnowDriftTiltBreak;
    if (resting || ![self apollo_hasLooseSnow]) {
        ApolloLog(@"[Snow] Drift stopped sliding (%.0f pt² off the ends)", _slideLost);
        _sliding = NO;
        _slideVelocity = 0;
        _slideDebt[0] = _slideDebt[1] = 0;
        return;
    }
    CGFloat offLeft = 0, offRight = 0;
    ApolloSnowDriftSlide(&_state, g, _slideVelocity * dt, (float)kApolloSnowDriftDusting, &offLeft, &offRight);
    _slideLost += offLeft + offRight;
    _slideDebt[0] += offLeft;
    _slideDebt[1] += offRight;
    for (NSInteger end = 0; end < 2; end++) {
        // A clump a frame at most, so a full drift pours off rather than bursting.
        NSInteger clumps = MIN(1, (NSInteger)(_slideDebt[end] / kApolloSnowDriftAreaPerClump));
        if (clumps <= 0) continue;
        _slideDebt[end] -= clumps * kApolloSnowDriftAreaPerClump;
        [self apollo_dropClumps:clumps offEnd:end == 0 ? -1.0 : 1.0 speed:_slideVelocity geometry:g];
    }
}

// MARK: Snow landing

- (CGFloat)apollo_surfaceYAtX:(CGFloat)x {
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    return ApolloSnowDriftSurfaceY(&_state, &g, x);
}

- (void)apollo_landAtX:(CGFloat)x area:(CGFloat)area {
    if (_mirror) return;
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    ApolloSnowDriftDeposit(&_state, &g, x, area, 7.0 + 6.0 * ApolloSnowDriftRandom(&_state));
    _lastFed = CACurrentMediaTime();
    [self apollo_wake];
}

- (void)apollo_addFineSnow:(CGFloat)depth {
    if (_mirror || depth <= 0) return;
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    ApolloSnowDriftAddFine(&_state, &g, (float)depth);
    _lastFed = CACurrentMediaTime();
    // Settling redraws it anyway.
    [self apollo_rebuildPath];
}

// With no snowfall feeding it (Snowfall off, Low Power Mode), a drift that
// was knocked bare fills back to its light covering over a minute or so.
- (void)apollo_queueRefill {
    if (_mirror || _refillQueued) return;
    _refillQueued = YES;
    __weak ApolloSnowDriftView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf apollo_refillTick];
    });
}

- (void)apollo_refillTick {
    _refillQueued = NO;
    if (!self.window || ApolloSnowDriftMeanHeight(&_state) >= [self apollo_covering]) return;
    if (!_touching && CACurrentMediaTime() - _lastFed > 4.0) {
        ApolloSnowDriftGeometry g = [self apollo_geometry];
        ApolloSnowDriftAddFine(&_state, &g, 0.1f);
        [self apollo_rebuildPath];
    }
    [self apollo_queueRefill];
}

// MARK: Open to snow

- (BOOL)apollo_isOpenToSnowIn:(UIWindow *)window now:(CFTimeInterval)now {
    if (_mirror || self.window != window) return NO;
    if (now - _openCheckedAt < 0.25) return _open;
    _openCheckedAt = now;
    _open = [self apollo_checkOpen];
    return _open;
}

- (BOOL)apollo_checkOpen {
    UIWindow *window = self.window;
    if (!window) return NO;
    CGFloat alpha = 1;
    for (UIView *view = self; view && view != window; view = view.superview) {
        if (view.hidden) return NO;
        alpha *= view.alpha;
    }
    if (alpha < 0.05) return NO;
    CGRect frame = [self convertRect:self.bounds toView:window];
    if (!CGRectIntersectsRect(frame, window.bounds)) return NO;
    // A presented screen over it (a sheet, a full-screen modal) keeps the snow
    // off; a popover or menu doesn't.
    UIViewController *root = window.rootViewController, *top = root;
    while (top.presentedViewController) top = top.presentedViewController;
    if (top && top != root && top.modalPresentationStyle != UIModalPresentationPopover) {
        UIView *shown = top.presentationController.presentedView ?: top.view;
        if (shown.window == window && CGRectIntersectsRect([shown convertRect:shown.bounds toView:window], frame)) return NO;
    }
    return YES;
}

// MARK: Touches

- (BOOL)apollo_snowContainsPoint:(CGPoint)point {
    if (_mirror) return NO;
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    if (point.x < g.x0 - 2.0 || point.x > g.x1 + 2.0) return NO;
    CGFloat x = MIN(g.b, MAX(g.a, point.x));
    CGFloat depth = ApolloSnowDriftHeightAt(&_state, &g, x);
    // A dusting is too thin to aim at: touches there are the content's.
    if (depth < kApolloSnowDriftDusting + 1.0) return NO;
    CGFloat ground = ApolloSnowDriftGroundY(&g, x);
    // Above the bar's edge only (a touch on the bar is the bar's), up to a
    // little over the snow.
    return point.y <= ground - 0.5 && point.y >= ground - depth - 5.0;
}

// A touch made up in code can carry no time.
static NSTimeInterval ApolloSnowDriftTouchTime(NSTimeInterval time) {
    return time > 0 ? time : CACurrentMediaTime();
}

- (void)apollo_touchBeganAt:(CGPoint)point time:(NSTimeInterval)time {
    if (_mirror) return;
    time = ApolloSnowDriftTouchTime(time);
    _touching = YES;
    _touchPoint = point;
    _touchTime = time;
    _touchVelocity = CGVectorMake(0, 0);
    _touchCleared = _touchFlung = _touchSpilled = _touchFastest = 0;
    _ballDebt = _spillDebt = 0;
    // A tap puffs up the snow under it.
    [self apollo_clearUnder:point speed:0 tapped:YES];
    [self apollo_wake];
}

- (void)apollo_touchMovedTo:(CGPoint)point time:(NSTimeInterval)time {
    if (!_touching) return;
    time = ApolloSnowDriftTouchTime(time);
    NSTimeInterval dt = MAX(1.0 / 240.0, time - _touchTime);
    CGFloat dx = point.x - _touchPoint.x, dy = point.y - _touchPoint.y;
    _touchVelocity = CGVectorMake(0.6 * dx / dt + 0.4 * _touchVelocity.dx, 0.6 * dy / dt + 0.4 * _touchVelocity.dy);
    CGFloat speed = hypot(_touchVelocity.dx, _touchVelocity.dy);
    _touchFastest = MAX(_touchFastest, speed);
    // Steps along the way, so a quick swipe clears all of its path.
    CGFloat distance = hypot(dx, dy);
    NSInteger steps = MAX(1, (NSInteger)ceil(distance / (kApolloSnowDriftTouchRadius * 0.4)));
    for (NSInteger i = 1; i <= steps; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)steps;
        [self apollo_clearUnder:CGPointMake(_touchPoint.x + dx * t, _touchPoint.y + dy * t) speed:speed tapped:NO];
    }
    _touchPoint = point;
    _touchTime = time;
    [self apollo_wake];
}

- (void)apollo_touchEnded {
    if (!_touching) return;
    _touching = NO;
    ApolloLog(@"[Snow] Drift touched: cleared %.0f pt² (%.0f flung, %.0f off the end), fastest %.0f pt/s",
              _touchCleared, _touchFlung, _touchSpilled, _touchFastest);
    [self apollo_queueRefill];
}

static CGFloat ApolloSnowDriftSmoothStep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    CGFloat t = MIN(1.0, MAX(0.0, (x - edge0) / (edge1 - edge0)));
    return t * t * (3.0 - 2.0 * t);
}

- (void)apollo_clearUnder:(CGPoint)point speed:(CGFloat)speed tapped:(BOOL)tapped {
    ApolloSnowDriftGeometry g = [self apollo_geometry];
    float removed[APOLLO_SNOW_DRIFT_COLUMNS];
    CGPoint scoop = CGPointMake(point.x, point.y + kApolloSnowDriftScoop);
    CGFloat area = ApolloSnowDriftCarve(&_state, &g, scoop, kApolloSnowDriftTouchRadius, kApolloSnowDriftDusting, removed);
    if (area < 0.05) return;
    _touchCleared += area;
    CGFloat direction = _touchVelocity.dx >= 0 ? 1.0 : -1.0;
    // A slow finger rides more of it along in its lip; the rest goes up as
    // powder and a few snowballs.
    CGFloat fling = tapped ? 1.0 : ApolloSnowDriftSmoothStep(kApolloSnowDriftPushSpeed, kApolloSnowDriftFlingSpeed, speed);
    CGFloat pushed = tapped ? 0.0 : area * kApolloSnowDriftLipShare * (1.0 - 0.6 * fling);
    if (pushed > 0.01) {
        CGFloat spill = ApolloSnowDriftPush(&_state, &g, point.x, direction, kApolloSnowDriftTouchRadius, pushed);
        _touchSpilled += spill;
        // A finger shoves it off in a few at a time, more of them than a slide.
        _spillDebt += spill;
        CGFloat perClump = kApolloSnowDriftAreaPerClump * 0.25;
        NSInteger clumps = MIN(3, (NSInteger)(_spillDebt / perClump));
        if (clumps > 0) {
            _spillDebt -= clumps * perClump;
            [self apollo_dropClumps:clumps offEnd:direction speed:_touchVelocity.dx * 0.25 geometry:&g];
        }
    }
    _touchFlung += area - pushed;
    // A tap puffs up a handful; a drag knocks one up for every so much it clears.
    NSInteger balls;
    if (tapped) {
        balls = MIN(4, MAX(2, (NSInteger)lround(area / 150.0)));
    } else {
        _ballDebt += area * (0.4 + 0.6 * fling) / kApolloSnowDriftAreaPerBall;
        balls = MIN(3, (NSInteger)_ballDebt);
        _ballDebt -= balls;
    }
    if (balls > 0) [self apollo_throwBalls:balls at:point direction:direction removed:removed tapped:tapped geometry:&g];
}

// Knocks `count` snowballs up off the cut a finger at point just made.
- (void)apollo_throwBalls:(NSInteger)count at:(CGPoint)point direction:(CGFloat)direction removed:(const float *)removed
                   tapped:(BOOL)tapped geometry:(const ApolloSnowDriftGeometry *)g {
    // Smaller off a pill's or a rail's thinner snow.
    CGFloat scale = MIN(1.0, MAX(0.55, g->maxHeight / 20.0));
    for (NSInteger k = 0; k < count; k++) {
        // Off the face of the cut ahead of the fingertip (all round it for a tap).
        CGFloat x = tapped ? point.x + (ApolloSnowDriftRandom(&_state) - 0.5) * kApolloSnowDriftTouchRadius * 1.4
                           : point.x + direction * kApolloSnowDriftTouchRadius * 0.5 + (ApolloSnowDriftRandom(&_state) - 0.5) * 8.0;
        x = MIN(g->b, MAX(g->a, x));
        NSInteger column = MIN(APOLLO_SNOW_DRIFT_COLUMNS - 1, MAX(0, (NSInteger)lround((x - g->a) / g->dx)));
        CGFloat depth = MAX(removed[column] / g->dx, ApolloSnowDriftHeightAt(&_state, g, x) - kApolloSnowDriftDusting);
        CGFloat y = ApolloSnowDriftGroundY(g, x) - kApolloSnowDriftDusting - depth * (0.4 + 0.5 * ApolloSnowDriftRandom(&_state));
        CGFloat r = (2.0 + 1.8 * ApolloSnowDriftRandom(&_state)) * scale;
        // Up 10 to 40 points and off to either side, barely carried along.
        CGVector velocity = CGVectorMake((ApolloSnowDriftRandom(&_state) - 0.5) * 150.0 + _touchVelocity.dx * 0.05,
                                         -((tapped ? 150.0 : 170.0) + 150.0 * ApolloSnowDriftRandom(&_state)));
        ApolloSnowThrowSnowball(self, CGPointMake(x, y), velocity, r);
    }
}

// Snow off an end tumbles down in clumps.
- (void)apollo_dropClumps:(NSInteger)count offEnd:(CGFloat)direction speed:(CGFloat)speed
                 geometry:(const ApolloSnowDriftGeometry *)g {
    CGFloat endX = direction > 0 ? g->b + (g->x1 - g->b) * 0.7 : g->a - (g->a - g->x0) * 0.7;
    CGFloat scale = MIN(1.0, MAX(0.6, g->maxHeight / 20.0));
    for (NSInteger k = 0; k < count; k++) {
        CGFloat y = ApolloSnowDriftGroundY(g, endX) - 1.0 - 4.0 * ApolloSnowDriftRandom(&_state);
        // Tipping over the end, nearly straight down.
        CGVector velocity = CGVectorMake(direction * (5.0 + 15.0 * ApolloSnowDriftRandom(&_state)) + speed * 0.08,
                                         -25.0 * ApolloSnowDriftRandom(&_state));
        CGFloat r = (1.2 + 1.4 * ApolloSnowDriftRandom(&_state)) * scale;
        ApolloSnowThrowSnowball(self, CGPointMake(endX, y), velocity, r);
    }
}

@end

NSInteger ApolloSnowDriftsOpenToSnow(UIView *view, ApolloSnowDriftSpot *spots, NSInteger capacity) {
    UIWindow *window = view.window;
    if (!window || !sApolloSnowDrifts.count) return 0;
    CFTimeInterval now = CACurrentMediaTime();
    NSInteger count = 0;
    for (ApolloSnowDriftView *drift in sApolloSnowDrifts) {
        if (count >= capacity) break;
        if (![drift apollo_isOpenToSnowIn:window now:now]) continue;
        spots[count].drift = drift;
        spots[count].origin = [drift convertPoint:CGPointZero toView:view];
        count++;
    }
    return count;
}

UIView *ApolloSnowAddDrift(UIView *target, UIView *container, CGFloat cornerRadius, uint32_t seed) {
    ApolloSnowDriftView *drift = [[ApolloSnowDriftView alloc] initWithCornerRadius:cornerRadius seed:seed mirror:NO];
    ApolloSnowAttachCap(drift, target, container);
    return drift;
}

UIView *ApolloSnowMakeFloatingDrift(CGFloat cornerRadius, uint32_t seed) {
    return [[ApolloSnowDriftView alloc] initWithCornerRadius:cornerRadius seed:seed mirror:NO];
}

UIView *ApolloSnowMakeDriftMirror(CGFloat cornerRadius) {
    return [[ApolloSnowDriftView alloc] initWithCornerRadius:cornerRadius seed:0 mirror:YES];
}
