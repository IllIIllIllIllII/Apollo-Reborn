// ApolloSnow — falling snow and snow caps, shared by the 4.2.0 What's New
// sheet (ApolloWhatsNewSnow) and Holiday Snow (ApolloHolidaySnow).
//
// Snowfall: every flake is its own small layer that a display link moves each
// frame, a slightly lumpy dot drifting down and swaying a little. Nearer
// flakes are bigger, brighter and faster. The rate scales with the view's
// width, so a wide view (the open iPhone Duo) gets the same density as a
// phone. Flakes are white in Dark Mode and an icy blue in Light Mode, where
// white would vanish against a light background.
//
// A snowfall view that hosts drifts (Holiday Snow's) also lets the near
// flakes land on the snow drifts in its window (ApolloSnowDrift), shows the
// snowballs a finger knocks off them, and takes the touches on their snow.
//
// Snow cap: a CAShapeLayer path (mounds along the top, draped over both
// corners, a few drips down the face) filled with a white-to-ice gradient and a
// soft shadow, so it reads on a light background and on any accent fill. The path is
// rebuilt only when the cap's size changes.

#import "ApolloSnow.h"

#import <QuartzCore/QuartzCore.h>

#import "ApolloCommon.h"
#import "ApolloSnowPrivate.h"

// MARK: - Display links

@interface ApolloSnowTicker : NSObject
@property (nonatomic, weak) id<ApolloSnowTicking> owner;
@end

@implementation ApolloSnowTicker
- (void)tick:(CADisplayLink *)link {
    id<ApolloSnowTicking> owner = self.owner;
    if (owner) {
        [owner apollo_tick:link];
    } else {
        [link invalidate];
    }
}
@end

CADisplayLink *ApolloSnowMakeDisplayLink(id<ApolloSnowTicking> owner) {
    // A display link retains its target, so it holds a weak go-between.
    ApolloSnowTicker *ticker = [ApolloSnowTicker new];
    ticker.owner = owner;
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick:)];
    if (@available(iOS 15.0, *)) {
        // Snow drifting at a few dozen points a second looks no smoother at 120.
        link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    }
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return link;
}

// MARK: - Flake images

static const NSInteger kApolloSnowFlakeShapes = 6;

static UIColor *ApolloSnowFlakeColor(BOOL icy) {
    return icy ? [UIColor colorWithRed:0.58 green:0.72 blue:0.89 alpha:1.0] : UIColor.whiteColor;
}

// A few lumpy dots, each a rounded polygon with uneven corners, so the flakes
// don't all look stamped from one circle.
static NSArray *ApolloSnowFlakeImages(BOOL icy) {
    static NSArray *white, *blue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *whites = [NSMutableArray array], *blues = [NSMutableArray array];
        uint32_t state = 0x5EED;
        CGSize size = CGSizeMake(8, 8);
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = MAX(2.0, UIScreen.mainScreen.scale);
        for (NSInteger shape = 0; shape < kApolloSnowFlakeShapes; shape++) {
            NSInteger corners = 6 + shape % 3;
            CGPoint points[8];
            for (NSInteger i = 0; i < corners; i++) {
                state = state * 1664525u + 1013904223u;
                CGFloat jitter = (CGFloat)(state >> 8) / (CGFloat)(1u << 24);
                CGFloat angle = 2.0 * M_PI * i / corners;
                CGFloat radius = 3.6 * (0.74 + 0.26 * jitter);
                points[i] = CGPointMake(4 + radius * cos(angle), 4 + radius * sin(angle));
            }
            // Through the midpoints, rounding each corner.
            UIBezierPath *path = [UIBezierPath bezierPath];
            CGPoint first = CGPointMake((points[0].x + points[1].x) / 2, (points[0].y + points[1].y) / 2);
            [path moveToPoint:first];
            for (NSInteger i = 1; i <= corners; i++) {
                CGPoint corner = points[i % corners], next = points[(i + 1) % corners];
                [path addQuadCurveToPoint:CGPointMake((corner.x + next.x) / 2, (corner.y + next.y) / 2) controlPoint:corner];
            }
            [path closePath];
            for (NSInteger tint = 0; tint < 2; tint++) {
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                UIImage *image = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
                    [ApolloSnowFlakeColor(tint == 1) setFill];
                    [path fill];
                }];
                [(tint == 1 ? blues : whites) addObject:(__bridge id)image.CGImage];
            }
        }
        white = whites;
        blue = blues;
    });
    return icy ? blue : white;
}

// A snowball knocked off a drift: a round lump the drift's color.
static CGImageRef ApolloSnowBallImage(BOOL icy) {
    static UIImage *white, *blue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGSize size = CGSizeMake(8, 8);
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = MAX(2.0, UIScreen.mainScreen.scale);
        for (NSInteger tint = 0; tint < 2; tint++) {
            // The drift's own colors (ApolloSnowDrift).
            UIColor *color = tint == 1 ? [UIColor colorWithRed:0.86 green:0.9 blue:0.95 alpha:1.0]
                                       : [UIColor colorWithWhite:0.87 alpha:1.0];
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
            UIImage *image = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
                [color setFill];
                [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.3, 0.3, 7.4, 7.4)] fill];
            }];
            if (tint == 1) blue = image; else white = image;
        }
    });
    return (icy ? blue : white).CGImage;
}

// MARK: - Snowfall

// Flakes per second across a 390 pt wide view at density 1.
static const CGFloat kApolloSnowFlakesPerSecond = 6.7;
// How much a landing flake adds to a drift, in square points (more than the
// flake: each stands for the fine snow falling with it).
static const CGFloat kApolloSnowFlakeArea = 16.0;
// Fine snow a drift gathers each second, in points, at density 1.
static const CGFloat kApolloSnowFineRate = 3.5;
// Only flakes at least this near land on a drift; the far ones pass in front.
static const CGFloat kApolloSnowLandingDepth = 0.35;
static const CGFloat kApolloSnowGravity = 1300.0;
// Tilted on its side, a flake drifts sideways this many times as fast as it
// falls (nearer, faster flakes the most), reaching that over about the second
// constant (seconds) so the flakes swing round rather than snap.
static const CGFloat kApolloSnowTiltCarry = 2.2;
static const CGFloat kApolloSnowTiltEase = 0.4;
// How far past the low side a tilt carries a flake before it comes back in
// on the high one.
static const CGFloat kApolloSnowWrapMargin = 12.0;
static const NSUInteger kApolloSnowMaxBalls = 80;

// A flake or a snowball.
@interface ApolloSnowBit : NSObject {
@public
    CALayer *layer;
    CGFloat x, y;          // where it is
    CGFloat baseX;         // a flake: where it is before its sway
    CGFloat carried;       // a flake: how far a tilt has carried it sideways
    CGFloat vx, vy;        // points per second
    CGFloat swayAmp, swayFreq, swayPhase;
    CGFloat age;
    CGFloat radius;
    CGFloat depth;         // a flake: 0 far ... 1 near
    CGFloat spin, angle;
    NSInteger shape;
    BOOL ball;
}
@end

@implementation ApolloSnowBit
@end

@interface ApolloSnowfallView : UIView <ApolloSnowTicking, ApolloSnowTiltWatching>
- (void)apollo_throwBallAt:(CGPoint)point velocity:(CGVector)velocity radius:(CGFloat)radius;
- (BOOL)apollo_hostsDrifts;
@end

// The snowfall views hosting drifts, weak.
static NSHashTable<ApolloSnowfallView *> *sApolloSnowHosts;

// What a touch at point would reach with the snowfall views out of the way.
static UIView *ApolloSnowViewUnder(UIView *snow, CGPoint point, UIEvent *event) {
    for (UIView *sub in snow.window.subviews.reverseObjectEnumerator) {
        if ([sub isKindOfClass:ApolloSnowfallView.class] || sub.hidden || sub.alpha < 0.01 || !sub.userInteractionEnabled) continue;
        UIView *hit = [sub hitTest:[snow convertPoint:point toView:sub] withEvent:event];
        if (hit) return hit;
    }
    return nil;
}

// A button floating over the content (not one in a scrolling list, which the
// snow covers): a touch on it is meant for it, not the snow.
static BOOL ApolloSnowIsFloatingControl(UIView *view) {
    BOOL control = NO;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIScrollView.class]) return NO;
        if ([v isKindOfClass:UIControl.class]) control = YES;
    }
    return control;
}

@implementation ApolloSnowfallView {
    BOOL _wanted;      // the owner asked for snow (ApolloSnowStartSnowfall)
    BOOL _snowing;     // flakes are falling right now
    BOOL _hostsDrifts;
    BOOL _icy;
    CGFloat _density;  // flake rate multiplier; 1 is the What's New sheet's
    NSMutableArray<ApolloSnowBit *> *_flakes;
    NSMutableArray<ApolloSnowBit *> *_balls;
    NSMutableArray<CALayer *> *_spareLayers;
    CADisplayLink *_link;
    CFTimeInterval _lastTick;
    CGFloat _spawnDebt;
    CGFloat _fineClock;
    CGFloat _tilt;     // the tilt the flakes are following, eased
    uint32_t _rng;
    NSMapTable<UITouch *, ApolloSnowDriftView *> *_touchDrifts;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.multipleTouchEnabled = YES;
        self.clipsToBounds = YES;
        self.isAccessibilityElement = NO;
        self.accessibilityElementsHidden = YES;
        _density = 1.0;
        _flakes = [NSMutableArray array];
        _balls = [NSMutableArray array];
        _spareLayers = [NSMutableArray array];
        _touchDrifts = [NSMapTable strongToWeakObjectsMapTable];
        _rng = arc4random() | 1u;
        _icy = self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
        // Reduce Motion can be switched on while the sheet is up; stop then,
        // and start again if it's switched back off.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(apollo_reduceMotionChanged:)
                                                   name:UIAccessibilityReduceMotionStatusDidChangeNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_link invalidate];
}

- (CGFloat)apollo_random {
    _rng = _rng * 1664525u + 1013904223u;
    return (CGFloat)(_rng >> 8) / (CGFloat)(1u << 24);
}

- (BOOL)apollo_hostsDrifts {
    return _hostsDrifts;
}

- (void)apollo_setHostsDrifts:(BOOL)hosts {
    _hostsDrifts = hosts;
    self.userInteractionEnabled = hosts;
    if (!sApolloSnowHosts) sApolloSnowHosts = [NSHashTable weakObjectsHashTable];
    if (hosts) {
        [sApolloSnowHosts addObject:self];
    } else {
        [sApolloSnowHosts removeObject:self];
    }
}

// MARK: Running

- (void)apollo_run {
    if (!self.window) return;
    if (!_link) _link = ApolloSnowMakeDisplayLink(self);
    if (_link.paused) _lastTick = 0;
    _link.paused = NO;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        _link.paused = YES;
        _lastTick = 0;
        return;
    }
    if (_snowing) ApolloSnowTiltWatch(self);
    if (_snowing || _flakes.count || _balls.count) [self apollo_run];
}

- (BOOL)apollo_wantsTilt {
    return _snowing && self.window && !self.hidden && self.alpha > 0.01;
}

- (CALayer *)apollo_takeLayer {
    CALayer *layer = _spareLayers.lastObject;
    if (layer) {
        [_spareLayers removeLastObject];
        layer.hidden = NO;
        return layer;
    }
    layer = [CALayer layer];
    // Moved every frame: no implicit animations to look up.
    NSNull *none = NSNull.null;
    layer.actions = @{ @"position": none, @"bounds": none, @"transform": none, @"contents": none,
                       @"opacity": none, @"hidden": none };
    layer.contentsScale = UIScreen.mainScreen.scale;
    [self.layer addSublayer:layer];
    return layer;
}

- (void)apollo_recycle:(ApolloSnowBit *)bit {
    bit->layer.hidden = YES;
    [_spareLayers addObject:bit->layer];
    bit->layer = nil;
}

- (CGFloat)apollo_flakesPerSecond {
    return kApolloSnowFlakesPerSecond * _density * MAX(0.6, CGRectGetWidth(self.bounds) / 390.0);
}

// A new flake, as if it had been falling for `age` seconds. NO if that would
// already have taken it past the bottom.
- (BOOL)apollo_spawnFlakeAged:(CGFloat)age {
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return NO;
    ApolloSnowBit *bit = [ApolloSnowBit new];
    bit->depth = pow([self apollo_random], 0.8);
    bit->radius = 0.6 + 1.1 * bit->depth + 0.2 * [self apollo_random];
    bit->vy = 18.0 + 34.0 * bit->depth + 8.0 * [self apollo_random];
    bit->swayAmp = (2.0 + 10.0 * [self apollo_random]) * (0.4 + 0.6 * bit->depth);
    bit->swayFreq = 0.4 + 0.9 * [self apollo_random];
    bit->swayPhase = 2.0 * M_PI * [self apollo_random];
    bit->vx = ([self apollo_random] - 0.5) * 8.0;
    bit->baseX = size.width * (-0.05 + 1.1 * [self apollo_random]);
    bit->spin = ([self apollo_random] - 0.5) * 1.6;
    bit->angle = 2.0 * M_PI * [self apollo_random];
    bit->shape = (NSInteger)([self apollo_random] * kApolloSnowFlakeShapes) % kApolloSnowFlakeShapes;
    bit->age = age;
    bit->y = -2.0 * bit->radius - 2.0 + bit->vy * age;
    if (bit->y - bit->radius > size.height) return NO;
    bit->x = bit->baseX + bit->vx * age + bit->swayAmp * sin(bit->swayFreq * age + bit->swayPhase);
    CALayer *layer = [self apollo_takeLayer];
    layer.contents = ApolloSnowFlakeImages(_icy)[bit->shape];
    layer.bounds = CGRectMake(0, 0, bit->radius * 2.0, bit->radius * 2.0);
    layer.opacity = (float)(0.3 + 0.55 * bit->depth);
    bit->layer = layer;
    [self apollo_place:bit];
    [_flakes addObject:bit];
    return YES;
}

- (void)apollo_place:(ApolloSnowBit *)bit {
    bit->layer.position = CGPointMake(bit->x, bit->y);
    if (!bit->ball) bit->layer.affineTransform = CGAffineTransformMakeRotation(bit->angle);
}

- (void)apollo_throwBallAt:(CGPoint)point velocity:(CGVector)velocity radius:(CGFloat)radius {
    if (!self.window || self.hidden) return;
    if (_balls.count >= kApolloSnowMaxBalls) return;
    ApolloSnowBit *bit = [ApolloSnowBit new];
    bit->ball = YES;
    bit->x = point.x;
    bit->y = point.y;
    bit->vx = velocity.dx;
    bit->vy = velocity.dy;
    bit->radius = MAX(0.6, radius);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CALayer *layer = [self apollo_takeLayer];
    layer.contents = (__bridge id)ApolloSnowBallImage(_icy);
    // A lump, not a perfect circle.
    CGFloat squash = 0.86 + 0.14 * ((CGFloat)arc4random_uniform(1000) / 1000.0);
    layer.bounds = CGRectMake(0, 0, bit->radius * 2.0, bit->radius * 2.0 * squash);
    layer.opacity = 1;
    layer.affineTransform = CGAffineTransformIdentity;
    bit->layer = layer;
    [self apollo_place:bit];
    [CATransaction commit];
    [_balls addObject:bit];
    [self apollo_run];
}

// Lands bit on whichever drift it has reached. YES if it did.
- (BOOL)apollo_land:(ApolloSnowBit *)bit spots:(const ApolloSnowDriftSpot *)spots count:(NSInteger)count {
    for (NSInteger i = 0; i < count; i++) {
        CGFloat x = bit->x - spots[i].origin.x, y = bit->y - spots[i].origin.y;
        CGFloat surface = [spots[i].drift apollo_surfaceYAtX:x];
        if (isnan(surface) || y < surface - bit->radius * 0.3 || y > surface + 5.0) continue;
        // A snowball lands as about its own size, so the few a cut throws
        // up don't fill it back in.
        CGFloat area = bit->ball ? M_PI * bit->radius * bit->radius * 0.8
                                 : kApolloSnowFlakeArea * (0.6 + 0.8 * bit->depth);
        [spots[i].drift apollo_landAtX:x area:area];
        return YES;
    }
    return NO;
}

- (void)apollo_tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    CGFloat dt = _lastTick > 0 ? (CGFloat)(now - _lastTick) : (CGFloat)1.0 / 60.0;
    _lastTick = now;
    // A stall (a busy main thread) doesn't send flakes leaping.
    dt = MIN(MAX(dt, 0.0), 0.05);
    CGSize size = self.bounds.size;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_snowing) {
        _spawnDebt += [self apollo_flakesPerSecond] * dt;
        while (_spawnDebt >= 1.0) {
            [self apollo_spawnFlakeAged:0];
            _spawnDebt -= 1.0;
        }
    }
    ApolloSnowDriftSpot spots[16];
    NSInteger spotCount = _hostsDrifts && !self.hidden ? ApolloSnowDriftsOpenToSnow(self, spots, 16) : 0;

    // The flakes lean with the phone, easing into each new tilt.
    CGFloat tilt = _flakes.count ? ApolloSnowTiltAlong(self) : 0;
    _tilt += (tilt - _tilt) * MIN(1.0, dt / kApolloSnowTiltEase);
    CGFloat span = size.width + 2.0 * kApolloSnowWrapMargin;
    for (NSInteger i = (NSInteger)_flakes.count - 1; i >= 0; i--) {
        ApolloSnowBit *bit = _flakes[(NSUInteger)i];
        bit->age += dt;
        bit->y += bit->vy * dt;
        bit->carried += _tilt * kApolloSnowTiltCarry * bit->vy * dt;
        bit->x = bit->baseX + bit->carried + bit->vx * bit->age + bit->swayAmp * sin(bit->swayFreq * bit->age + bit->swayPhase);
        // Carried out the low side, it comes back in on the high one.
        if (_tilt < 0 && bit->x < -kApolloSnowWrapMargin) {
            bit->baseX += span;
            bit->x += span;
        } else if (_tilt > 0 && bit->x > size.width + kApolloSnowWrapMargin) {
            bit->baseX -= span;
            bit->x -= span;
        }
        bit->angle += bit->spin * dt;
        BOOL gone = bit->y - bit->radius > size.height + 2.0;
        if (!gone && spotCount && bit->depth >= kApolloSnowLandingDepth) gone = [self apollo_land:bit spots:spots count:spotCount];
        if (gone) {
            [self apollo_recycle:bit];
            [_flakes removeObjectAtIndex:(NSUInteger)i];
            continue;
        }
        [self apollo_place:bit];
    }

    for (NSInteger i = (NSInteger)_balls.count - 1; i >= 0; i--) {
        ApolloSnowBit *bit = _balls[(NSUInteger)i];
        bit->age += dt;
        bit->vy += kApolloSnowGravity * dt;
        bit->vx *= (1.0 - MIN(1.0, 0.8 * dt));
        bit->x += bit->vx * dt;
        bit->y += bit->vy * dt;
        BOOL gone = bit->y - bit->radius > size.height + 2.0 || bit->x < -30.0 || bit->x > size.width + 30.0;
        // Falling again (and clear of where it was thrown from): it can land.
        if (!gone && spotCount && bit->vy > 0 && bit->age > 0.08) gone = [self apollo_land:bit spots:spots count:spotCount];
        if (gone) {
            [self apollo_recycle:bit];
            [_balls removeObjectAtIndex:(NSUInteger)i];
            continue;
        }
        [self apollo_place:bit];
    }

    // The fine snow falling with the flakes builds up the drifts it can reach.
    if (_snowing && spotCount) {
        _fineClock += dt;
        if (_fineClock >= 0.25) {
            CGFloat depth = kApolloSnowFineRate * _density * _fineClock;
            for (NSInteger i = 0; i < spotCount; i++) [spots[i].drift apollo_addFineSnow:depth];
            _fineClock = 0;
        }
    }
    [CATransaction commit];

    if (!_snowing && !_flakes.count && !_balls.count) {
        _link.paused = YES;
        _lastTick = 0;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (![self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) return;
    BOOL icy = self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
    if (icy == _icy) return;
    _icy = icy;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    NSArray *images = ApolloSnowFlakeImages(icy);
    for (ApolloSnowBit *bit in _flakes) bit->layer.contents = images[bit->shape];
    for (ApolloSnowBit *bit in _balls) bit->layer.contents = (__bridge id)ApolloSnowBallImage(icy);
    [CATransaction commit];
}

- (void)apollo_startSnowing {
    // Start ten seconds in, so flakes are already drifting down the top half
    // of the sheet as the header lands instead of all entering at the top.
    [self apollo_startSnowingSecondsIn:10.0];
}

- (void)apollo_startSnowingSecondsIn:(CFTimeInterval)secondsIn {
    _wanted = YES;
    if (_snowing) return;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        ApolloLog(@"[Snow] Snowfall skipped (Reduce Motion)");
        return;
    }
    _snowing = YES;
    _spawnDebt = 0;
    _fineClock = 0;
    ApolloSnowTiltWatch(self);
    // The flakes that would be on their way down by now.
    NSInteger already = (NSInteger)lround([self apollo_flakesPerSecond] * secondsIn);
    NSInteger shown = 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSInteger i = 0; i < already; i++) {
        if ([self apollo_spawnFlakeAged:(CGFloat)secondsIn * [self apollo_random]]) shown++;
    }
    [CATransaction commit];
    [self apollo_run];
    ApolloLog(@"[Snow] Snowfall started across %.0fx%.0f (%.1f flakes/s, %ld already falling, %@)",
              CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds), [self apollo_flakesPerSecond], (long)shown,
              _hostsDrifts ? @"lands on drifts" : @"no drifts");
}

- (void)apollo_setDensity:(CGFloat)density {
    _density = MAX(0.0, density);
}

// A flake crosses a phone-tall view in under 20 s and an open iPhone Duo in
// under 30, so starting that far in shows the view as full as this density
// ever gets it.
- (void)apollo_refill {
    if (!_snowing) return;
    [self apollo_clearSnow];
    [self apollo_startSnowingSecondsIn:30.0];
}

// Stops and clears the flakes already falling, not just new ones. Snowballs
// in the air finish their fall.
- (void)apollo_clearSnow {
    _snowing = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (ApolloSnowBit *bit in _flakes) [self apollo_recycle:bit];
    [_flakes removeAllObjects];
    [CATransaction commit];
}

- (void)apollo_stopSnowing {
    _wanted = NO;
    if (_snowing || _flakes.count) [self apollo_clearSnow];
}

- (void)apollo_reduceMotionChanged:(NSNotification *)note {
    // Before the sheet has appeared there's nothing to stop or resume.
    if (!_wanted) return;
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        [self apollo_startSnowing];
        return;
    }
    if (!_snowing) return;
    [self apollo_clearSnow];
    ApolloLog(@"[Snow] Snowfall stopped (Reduce Motion turned on)");
}

// MARK: Touches on drifts

- (ApolloSnowDriftView *)apollo_driftAtPoint:(CGPoint)point {
    ApolloSnowDriftSpot spots[16];
    NSInteger count = ApolloSnowDriftsOpenToSnow(self, spots, 16);
    for (NSInteger i = 0; i < count; i++) {
        CGPoint inDrift = CGPointMake(point.x - spots[i].origin.x, point.y - spots[i].origin.y);
        if ([spots[i].drift apollo_snowContainsPoint:inDrift]) return spots[i].drift;
    }
    return nil;
}

// Only touches on a drift's snow stop here; everything else passes through.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!_hostsDrifts || self.hidden || !self.window || UIAccessibilityIsReduceMotionEnabled()) return nil;
    if (![self apollo_driftAtPoint:point]) return nil;
    if (ApolloSnowIsFloatingControl(ApolloSnowViewUnder(self, point, event))) return nil;
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) {
        ApolloSnowDriftView *drift = [self apollo_driftAtPoint:[touch locationInView:self]];
        if (!drift) continue;
        [_touchDrifts setObject:drift forKey:touch];
        [drift apollo_touchBeganAt:[touch locationInView:drift] time:touch.timestamp];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) {
        ApolloSnowDriftView *drift = [_touchDrifts objectForKey:touch];
        if (!drift) continue;
        // Every sample since the last frame, so a quick swipe cuts a clean
        // groove rather than a row of holes.
        // They end where the touch is now; samples that don't are left over
        // from another touch (a reused event) and would replay its path.
        NSArray<UITouch *> *samples = [event coalescedTouchesForTouch:touch];
        CGPoint now = [touch locationInView:drift], last = [samples.lastObject locationInView:drift];
        if (!samples.count || hypot(now.x - last.x, now.y - last.y) > 0.5) samples = @[ touch ];
        for (UITouch *sample in samples) {
            [drift apollo_touchMovedTo:[sample locationInView:drift] time:sample.timestamp];
        }
    }
}

- (void)apollo_endTouches:(NSSet<UITouch *> *)touches {
    for (UITouch *touch in touches) {
        [[_touchDrifts objectForKey:touch] apollo_touchEnded];
        [_touchDrifts removeObjectForKey:touch];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self apollo_endTouches:touches];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self apollo_endTouches:touches];
}

@end

UIView *ApolloSnowMakeSnowfallView(void) {
    return [[ApolloSnowfallView alloc] initWithFrame:CGRectZero];
}

void ApolloSnowStartSnowfall(UIView *snowfallView) {
    if ([snowfallView isKindOfClass:[ApolloSnowfallView class]]) {
        [(ApolloSnowfallView *)snowfallView apollo_startSnowing];
    }
}

void ApolloSnowStopSnowfall(UIView *snowfallView) {
    if ([snowfallView isKindOfClass:[ApolloSnowfallView class]]) {
        [(ApolloSnowfallView *)snowfallView apollo_stopSnowing];
    }
}

void ApolloSnowSetSnowfallDensity(UIView *snowfallView, CGFloat density) {
    if ([snowfallView isKindOfClass:[ApolloSnowfallView class]]) {
        [(ApolloSnowfallView *)snowfallView apollo_setDensity:density];
    }
}

void ApolloSnowRefillSnowfall(UIView *snowfallView) {
    if ([snowfallView isKindOfClass:[ApolloSnowfallView class]]) {
        [(ApolloSnowfallView *)snowfallView apollo_refill];
    }
}

void ApolloSnowSetSnowfallHostsDrifts(UIView *snowfallView, BOOL hosts) {
    if ([snowfallView isKindOfClass:[ApolloSnowfallView class]]) {
        [(ApolloSnowfallView *)snowfallView apollo_setHostsDrifts:hosts];
    }
}

void ApolloSnowThrowSnowball(UIView *view, CGPoint point, CGVector velocity, CGFloat radius) {
    UIWindow *window = view.window;
    if (!window) return;
    for (ApolloSnowfallView *host in sApolloSnowHosts) {
        if (host.window != window || host.hidden) continue;
        [host apollo_throwBallAt:[view convertPoint:point toView:host] velocity:velocity radius:radius];
        return;
    }
}

// MARK: - Snow cap

@implementation ApolloSnowCapView {
    CGFloat _cornerRadius;   // the target's corner radius; < 0 follows the target as a capsule
    __weak UIView *_target;  // read for a capsule's radius
    CGFloat _builtForRadius;
    CGFloat _rise;           // how far the mound sits above the target's top edge
    CGFloat _inset;          // how far the cap overhangs each side of the target
    CGFloat _hang;           // how far the cap reaches below the target's top edge
    uint32_t _seed;
    CGSize _builtForSize;
    // The most mounds and drips a width has needed. The path keeps that many
    // segments, so a resize morphs it (Core Animation only morphs paths with
    // matching segments); a narrower width flattens the ones it doesn't use.
    NSInteger _mounds;
    NSInteger _drips;
    CAGradientLayer *_fill;
    CAShapeLayer *_shape;
}

- (instancetype)initWithCornerRadius:(CGFloat)cornerRadius rise:(CGFloat)rise inset:(CGFloat)inset seed:(uint32_t)seed {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _cornerRadius = cornerRadius;
        _rise = rise;
        _inset = inset;
        _seed = seed;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.isAccessibilityElement = NO;
        self.accessibilityElementsHidden = YES;

        _shape = [CAShapeLayer layer];
        _fill = [CAGradientLayer layer];
        _fill.startPoint = CGPointMake(0.5, 0.0);
        _fill.endPoint = CGPointMake(0.5, 1.0);
        _fill.mask = _shape;
        [self.layer addSublayer:_fill];
        self.layer.shadowOffset = CGSizeMake(0, 0.8);
        [self apollo_applyColors];
    }
    return self;
}

- (void)apollo_applyColors {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIColor *top = dark ? [UIColor colorWithWhite:0.96 alpha:1.0] : UIColor.whiteColor;
    UIColor *bottom = dark ? [UIColor colorWithRed:0.80 green:0.87 blue:0.95 alpha:1.0]
                           : [UIColor colorWithRed:0.86 green:0.92 blue:0.98 alpha:1.0];
    _fill.colors = @[ (id)top.CGColor, (id)top.CGColor, (id)bottom.CGColor ];
    _fill.locations = @[ @0.0, @0.35, @1.0 ];
    // A soft edge so the white mound still reads against a white sheet.
    self.layer.shadowColor = (dark ? UIColor.blackColor
                                   : [UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0]).CGColor;
    self.layer.shadowOpacity = dark ? 0.5f : 0.32f;
    self.layer.shadowRadius = dark ? 1.5 : 1.2;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) {
        [self apollo_applyColors];
    }
}

// Deterministic jitter, so a cap keeps its shape across relayouts.
static CGFloat ApolloSnowCapRandom(uint32_t *state) {
    *state = *state * 1664525u + 1013904223u;
    return (CGFloat)(*state >> 8) / (CGFloat)(1u << 24);
}

- (void)apollo_setTarget:(UIView *)target {
    _target = target;
}

- (UIView *)apollo_target { return _target; }
- (CGFloat)apollo_rise { return _rise; }
- (CGFloat)apollo_inset { return _inset; }
- (CGFloat)apollo_hang { return _hang; }
- (void)apollo_setHang:(CGFloat)hang { _hang = hang; }
- (uint32_t)apollo_seed { return _seed; }
- (CAGradientLayer *)apollo_fillLayer { return _fill; }

// A capsule's radius is half its target's narrower side (its height on a bottom
// bar, its width on a vertical rail), which changes as a tab bar minimizes.
- (CGFloat)apollo_currentCornerRadius {
    if (_cornerRadius >= 0) return _cornerRadius;
    CGSize size = _target.bounds.size;
    return MIN(size.width, size.height) / 2.0;
}

// The control point for the snow's underside between the end of a drape and
// the face: on a rounded target, the chord's midpoint pulled toward the
// corner's center, so the underside stays on the target rather than showing a
// sliver of background under the snow.
static CGPoint ApolloSnowCapUnderside(CGPoint a, CGPoint b, CGPoint center, BOOL rounded, CGPoint squareControl) {
    if (!rounded) return squareControl;
    CGPoint mid = CGPointMake((a.x + b.x) / 2.0, (a.y + b.y) / 2.0);
    CGFloat dx = center.x - mid.x, dy = center.y - mid.y, len = hypot(dx, dy);
    if (len < 0.01) return mid;
    return CGPointMake(mid.x + dx / len * 2.0, mid.y + dy / len * 2.0);
}

- (UIBezierPath *)apollo_pathForSize:(CGSize)size radius:(CGFloat)radius {
    uint32_t state = _seed * 2654435761u + 1u;
    CGFloat W = size.width, H = size.height;
    CGFloat x0 = _inset, x1 = W - _inset;          // the target's left and right edges
    CGFloat top = _rise + kApolloSnowCapHeadroom;  // the target's top edge
    CGFloat R = MIN(radius, (x1 - x0) / 2.0);
    CGFloat hang = H - top;                        // room below the target's top edge
    CGFloat drape = MIN(R * 0.65, hang - 2.0);     // how far the ends slide over the corners
    CGFloat face = top + MIN(6.0, hang * 0.38);    // the snow's lower edge on the face
    CGFloat maxDrip = MAX(1.0, H - face - 0.5);
    CGFloat shoulder = R * 0.55;

    // Each end drapes over the corner with a rounded top and lands on the
    // target's edge. On a rounded target that edge curves inward, so the end
    // lands on the corner's arc (plus a hair of overhang) rather than out at
    // the straight side, where it would hang in the air past the corner.
    BOOL rounded = R >= 4.0;
    CGFloat overhang = 1.0;
    CGFloat cornerInset = rounded ? R - sqrt(MAX(0.0, R * R - (R - drape) * (R - drape))) : 0;
    CGPoint leftCenter = CGPointMake(x0 + R, top + R), rightCenter = CGPointMake(x1 - R, top + R);
    CGPoint leftEnd = CGPointMake(x0 + cornerInset - overhang, top + drape);
    CGPoint rightEnd = CGPointMake(W - leftEnd.x, leftEnd.y);

    UIBezierPath *path = [UIBezierPath bezierPath];
    // Left end, draped over the corner, then up onto the top edge.
    [path moveToPoint:leftEnd];
    [path addQuadCurveToPoint:CGPointMake(x0 + shoulder, top - _rise * 0.78)
                 controlPoint:CGPointMake(leftEnd.x - 1.5, top - _rise * 0.55)];

    // Mounds along the top, of uneven widths and heights so it reads as a
    // drift rather than a scalloped trim. As many as this width needs, so a cap
    // that shrank looks just like one made at this size.
    CGFloat spanStart = x0 + shoulder, spanEnd = x1 - shoulder;
    NSInteger mounds = MIN(64, MAX(2, (NSInteger)lround((spanEnd - spanStart) / 64.0)));
    _mounds = MAX(_mounds, mounds);
    CGFloat weights[64], total = 0;
    for (NSInteger i = 0; i < mounds; i++) {
        weights[i] = 0.65 + 0.7 * ApolloSnowCapRandom(&state);
        total += weights[i];
    }
    CGFloat startX = spanStart;
    for (NSInteger i = 0; i < mounds; i++) {
        CGFloat width = (spanEnd - spanStart) * weights[i] / total;
        BOOL last = (i == mounds - 1);
        CGFloat endY = last ? top - _rise * 0.78 : top - _rise * (0.5 + 0.3 * ApolloSnowCapRandom(&state));
        CGFloat peakX = startX + width * (0.3 + 0.4 * ApolloSnowCapRandom(&state));
        CGFloat peakY = top - _rise * (1.05 + 0.35 * ApolloSnowCapRandom(&state));
        [path addQuadCurveToPoint:CGPointMake(startX + width, endY) controlPoint:CGPointMake(peakX, peakY)];
        startX += width;
    }
    // The mounds a wider size had, flat at the end of the top edge.
    CGPoint topEnd = path.currentPoint;
    for (NSInteger i = mounds; i < _mounds; i++) [path addQuadCurveToPoint:topEnd controlPoint:topEnd];

    // Right end, over the corner and down.
    [path addQuadCurveToPoint:rightEnd controlPoint:CGPointMake(rightEnd.x + 1.5, top - _rise * 0.55)];
    CGPoint rightFace = CGPointMake(x1 - R * 0.45, face);
    [path addQuadCurveToPoint:rightFace
                 controlPoint:ApolloSnowCapUnderside(rightEnd, rightFace, rightCenter, rounded, CGPointMake(x1 - 1.0, face + 1.0))];

    // The lower edge back to the left, with a few drips down the face.
    CGFloat dripLeft = x0 + R, dripRight = x1 - R;
    NSInteger drips = MAX(1, (NSInteger)((dripRight - dripLeft) / 70.0));
    _drips = MAX(_drips, drips);
    CGFloat cursor = x1 - R * 0.45;
    // The drips a wider size had, flat where the lower edge starts.
    for (NSInteger i = drips; i < _drips; i++) {
        CGPoint flat = path.currentPoint;
        [path addQuadCurveToPoint:flat controlPoint:flat];
        [path addCurveToPoint:flat controlPoint1:flat controlPoint2:flat];
        [path addCurveToPoint:flat controlPoint1:flat controlPoint2:flat];
    }
    for (NSInteger i = drips - 1; i >= 0; i--) {
        CGFloat slot = (dripRight - dripLeft) / drips;
        CGFloat cx = dripLeft + slot * (i + 0.3 + 0.4 * ApolloSnowCapRandom(&state));
        CGFloat w = MIN(slot * 0.3, 3.5 + 3.0 * ApolloSnowCapRandom(&state));
        CGFloat L = MIN(maxDrip, (0.3 + 0.7 * ApolloSnowCapRandom(&state)) * maxDrip);
        // A round button has no room for a drip. As one stretches (a morph, a tab
        // bar shrinking to its pill) a full-length drip would hang as a thin
        // sliver, so drips shrink away as their slot narrows.
        CGFloat room = MIN(1.0, MAX(0.0, (slot - 14.0) / 16.0));
        w *= room;
        L *= room;
        // A gentle wave up to the drip.
        [path addQuadCurveToPoint:CGPointMake(cx + w, face)
                     controlPoint:CGPointMake((cursor + cx + w) / 2.0, face + 0.5 + 2.5 * ApolloSnowCapRandom(&state))];
        [path addCurveToPoint:CGPointMake(cx, face + L)
                controlPoint1:CGPointMake(cx + w * 0.9, face + L * 0.6)
                controlPoint2:CGPointMake(cx + w * 0.6, face + L)];
        [path addCurveToPoint:CGPointMake(cx - w, face)
                controlPoint1:CGPointMake(cx - w * 0.6, face + L)
                controlPoint2:CGPointMake(cx - w * 0.9, face + L * 0.6)];
        cursor = cx - w;
    }
    CGFloat leftFace = x0 + R * 0.45;
    [path addQuadCurveToPoint:CGPointMake(leftFace, face)
                 controlPoint:CGPointMake((cursor + leftFace) / 2.0, face + 0.5 + 2.5 * ApolloSnowCapRandom(&state))];
    [path addQuadCurveToPoint:leftEnd
                 controlPoint:ApolloSnowCapUnderside(CGPointMake(leftFace, face), leftEnd, leftCenter, rounded,
                                                     CGPointMake(x0 + 1.0, face + 1.0))];
    [path closePath];
    return path;
}

// A copy of the animation resizing this view (a tab bar minimizing or
// expanding), for the path, so the snow reshapes with its target instead of
// snapping to the final shape.
- (CAAnimation *)apollo_pathAnimationFrom:(CGPathRef)from to:(CGPathRef)to {
    CAAnimation *resize = nil;
    for (NSString *key in @[ @"bounds.size", @"bounds", @"bounds.size.width" ]) {
        resize = [self.layer animationForKey:key];
        if (resize) break;
    }
    if (!resize || !from) return nil;
    CABasicAnimation *animation;
    if ([resize isKindOfClass:CASpringAnimation.class]) {
        CASpringAnimation *spring = (CASpringAnimation *)resize;
        CASpringAnimation *copy = [CASpringAnimation animationWithKeyPath:@"path"];
        copy.mass = spring.mass;
        copy.stiffness = spring.stiffness;
        copy.damping = spring.damping;
        copy.initialVelocity = spring.initialVelocity;
        animation = copy;
    } else {
        animation = [CABasicAnimation animationWithKeyPath:@"path"];
    }
    animation.duration = resize.duration;
    animation.beginTime = resize.beginTime;
    animation.timingFunction = resize.timingFunction;
    animation.fillMode = kCAFillModeBackwards;
    animation.fromValue = (__bridge id)from;
    animation.toValue = (__bridge id)to;
    return animation;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // Layer geometry only; nothing here feeds Auto Layout.
    CGSize size = self.bounds.size;
    CGFloat radius = [self apollo_currentCornerRadius];
    if (size.width < 8 || size.height < 4) return;
    if (CGSizeEqualToSize(size, _builtForSize) && radius == _builtForRadius) return;
    _builtForSize = size;
    _builtForRadius = radius;
    UIBezierPath *path = [self apollo_pathForSize:size radius:radius];
    CGPathRef shown = ((CAShapeLayer *)_shape.presentationLayer ?: _shape).path;
    CAAnimation *animation = [self apollo_pathAnimationFrom:shown to:path.CGPath];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // Wider than any target, so only the path changes as the cap resizes; the
    // gradient runs top to bottom, so its width doesn't show.
    CGRect fill = CGRectMake(0, 0, MAX(4000.0, size.width), size.height);
    _fill.frame = fill;
    _shape.frame = fill;
    _shape.path = path.CGPath;
    self.layer.shadowPath = path.CGPath;
    if (animation) {
        [_shape addAnimation:animation forKey:@"path"];
        CABasicAnimation *shadow = [animation copy];
        shadow.keyPath = @"shadowPath";
        [self.layer addAnimation:shadow forKey:@"shadowPath"];
    }
    [CATransaction commit];
}

- (void)apollo_rebuildPath {
    CGSize size = self.bounds.size;
    if (size.width < 8 || size.height < 4) return;
    CGFloat radius = [self apollo_currentCornerRadius];
    _builtForSize = size;
    _builtForRadius = radius;
    UIBezierPath *path = [self apollo_pathForSize:size radius:radius];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect fill = CGRectMake(0, 0, MAX(4000.0, size.width), size.height);
    _fill.frame = fill;
    _shape.frame = fill;
    _shape.path = path.CGPath;
    self.layer.shadowPath = path.CGPath;
    [CATransaction commit];
}

- (void)apollo_invalidatePath {
    _builtForSize = CGSizeZero;
    [self setNeedsLayout];
}

@end

static ApolloSnowCapView *ApolloSnowMakeCapView(UIView *target, CGFloat cornerRadius, BOOL compact, uint32_t seed) {
    // A button gets a taller mound and longer drips than the 64pt header icon.
    CGFloat rise = compact ? 6.0 : 10.0;
    CGFloat hang = compact ? 9.0 : 16.0;
    CGFloat inset = compact ? 2.0 : 3.0;
    ApolloSnowCapView *cap = [[ApolloSnowCapView alloc] initWithCornerRadius:cornerRadius rise:rise inset:inset seed:seed];
    [cap apollo_setTarget:target];
    [cap apollo_setHang:hang];
    return cap;
}

UIView *ApolloSnowAddCap(UIView *target, UIView *container, CGFloat cornerRadius, BOOL compact, uint32_t seed) {
    ApolloSnowCapView *cap = ApolloSnowMakeCapView(target, cornerRadius, compact, seed);
    ApolloSnowAttachCap(cap, target, container);
    return cap;
}

void ApolloSnowAttachCap(ApolloSnowCapView *cap, UIView *target, UIView *container) {
    [cap apollo_setTarget:target];
    CGFloat rise = [cap apollo_rise], inset = [cap apollo_inset], hang = [cap apollo_hang];
    if (container == target) {
        // Inside the target, sized by autoresizing: no constraint reaches
        // outside it, so UIKit can move a view it owns (a tab bar platter)
        // between parents without tearing down our constraints.
        CGRect bounds = target.bounds;
        CGFloat height = rise + kApolloSnowCapHeadroom + hang;
        cap.frame = CGRectMake(-inset, -(rise + kApolloSnowCapHeadroom), CGRectGetWidth(bounds) + 2 * inset, height);
        cap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleBottomMargin;
        // Over the target's own content (icons, and the glass that swells as it's
        // pressed), whatever UIKit adds to it later, so the snow stays solid.
        cap.layer.zPosition = 1000;
        [target addSubview:cap];
        return;
    }
    cap.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:cap];
    [NSLayoutConstraint activateConstraints:@[
        [cap.leadingAnchor constraintEqualToAnchor:target.leadingAnchor constant:-inset],
        [cap.trailingAnchor constraintEqualToAnchor:target.trailingAnchor constant:inset],
        [cap.topAnchor constraintEqualToAnchor:target.topAnchor constant:-(rise + kApolloSnowCapHeadroom)],
        [cap.heightAnchor constraintEqualToConstant:rise + kApolloSnowCapHeadroom + hang],
    ]];
}

UIView *ApolloSnowMakeFloatingCap(CGFloat cornerRadius, BOOL compact, uint32_t seed) {
    return ApolloSnowMakeCapView(nil, cornerRadius, compact, seed);
}

void ApolloSnowPlaceCap(UIView *capView, UIView *target) {
    if (!capView.superview) return;
    ApolloSnowPlaceCapOverFrame(capView, target, [target convertRect:target.bounds toView:capView.superview]);
}

void ApolloSnowPlaceCapOverFrame(UIView *capView, UIView *target, CGRect frame) {
    if (![capView isKindOfClass:ApolloSnowCapView.class] || !capView.superview) return;
    ApolloSnowCapView *cap = (ApolloSnowCapView *)capView;
    CGFloat rise = [cap apollo_rise], inset = [cap apollo_inset];
    CGRect capFrame = CGRectMake(CGRectGetMinX(frame) - inset, CGRectGetMinY(frame) - (rise + kApolloSnowCapHeadroom),
                                 CGRectGetWidth(frame) + 2 * inset, rise + kApolloSnowCapHeadroom + [cap apollo_hang]);
    // Already there: a slide in flight carries on.
    if ([cap apollo_target] == target && CGRectEqualToRect(cap.frame, capFrame)) return;
    [cap apollo_setTarget:target];
    cap.frame = capFrame;
    // Rebuild the path now, inside any animation block, so it reshapes with the frame.
    [cap layoutIfNeeded];
}

UIView *ApolloSnowCapTarget(UIView *capView) {
    if (![capView isKindOfClass:ApolloSnowCapView.class]) return nil;
    return [(ApolloSnowCapView *)capView apollo_target];
}
