#import <UIKit/UIKit.h>

// Falling snow, snow caps and snow drifts, shared by the 4.2.0 What's New
// sheet (ApolloWhatsNewSnow) and Holiday Snow (ApolloHolidaySnow). The views
// ignore accessibility, and touches unless they're on a drift's snow.
//
// Called from Objective-C++ (.xm), defined in plain ObjC, so the declarations
// are wrapped in extern "C".
NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// A touch-through view that snows across its bounds. Each new flake starts
// somewhere across its width as it is then, so folds and rotations keep the
// snow spanning it. Nothing falls
// until ApolloSnowStartSnowfall. With Reduce Motion on it stays empty, and
// switching Reduce Motion on or off while it's wanted clears or restarts it.
UIView *ApolloSnowMakeSnowfallView(void);
void ApolloSnowStartSnowfall(UIView *snowfallView);
// Stops and clears the flakes already falling.
void ApolloSnowStopSnowfall(UIView *snowfallView);
// Flake-rate multiplier: 1 is the What's New sheet's density, lower is sparser
// and 0 lets the flakes already falling finish with none after them. New
// flakes come at the new rate at once; the ones on screen fall on as they were.
void ApolloSnowSetSnowfallDensity(UIView *snowfallView, CGFloat density);
// Clears the snow and starts it again as if it had been falling at its density
// for a while, so a changed density shows over the whole view straight away.
// Does nothing unless snow is falling.
void ApolloSnowRefillSnowfall(UIView *snowfallView);
// With YES, the snowfall view lands its nearer flakes (and fine snow with
// them) on the drifts in its window, shows the snowballs a finger knocks off
// them even while no snow falls, and takes the touches on their snow. Every
// other touch still passes through it. One per window.
void ApolloSnowSetSnowfallHostsDrifts(UIView *snowfallView, BOOL hosts);

// Puts a cap of snow on `target`, a rounded rect with the given corner radius:
// a lumpy mound along its top edge that drapes over the corners and drips a
// little down its face. The cap is added to `container` (target itself when it
// doesn't clip, or a non-clipping ancestor). Inside target it's sized by
// autoresizing, so nothing ties it to views outside; in an ancestor it's
// pinned to target with Auto Layout. Either way it follows target's size.
// `compact` gives a smaller mound and shorter drips for an icon-sized target.
// `seed` varies the lumps and drips. A negative cornerRadius makes target a
// capsule: the cap follows half its narrower side.
UIView *ApolloSnowAddCap(UIView *target, UIView *container, CGFloat cornerRadius, BOOL compact, uint32_t seed);

// A cap that isn't tied to a target: add it to a view, then place it with
// ApolloSnowPlaceCap, which fits it over a target (in any view under the same
// window) by frame. Placing it again inside an animation block slides and
// reshapes it onto the new target; placing it where it already is does nothing.
UIView *ApolloSnowMakeFloatingCap(CGFloat cornerRadius, BOOL compact, uint32_t seed);
void ApolloSnowPlaceCap(UIView *cap, UIView *target);
// Places a floating cap over `frame`, in its superview's coordinates: where
// `target` shows on screen when that isn't its own frame (mid-animation).
void ApolloSnowPlaceCapOverFrame(UIView *cap, UIView *target, CGRect frame);
// The view a cap sits on.
UIView *_Nullable ApolloSnowCapTarget(UIView *cap);

// A snow drift: a cap (placed like ApolloSnowAddCap's, and moved by
// ApolloSnowPlaceCap and friends) whose snow piles up as flakes land on it,
// settles, is cut through by a finger (knocking up a few snowballs), and
// slides off the low end when the phone tilts. It starts with a light covering. A hosting snowfall view in its window feeds
// and touches it; without one it slowly fills back to that covering.
UIView *ApolloSnowAddDrift(UIView *target, UIView *container, CGFloat cornerRadius, uint32_t seed);
UIView *ApolloSnowMakeFloatingDrift(CGFloat cornerRadius, uint32_t seed);
// A floating drift that shows the snow of the drift on whichever target it's
// placed over, for a moment while one target turns into another: placed again
// inside an animation block, it morphs from one's snow to the other's. Snow
// doesn't land on it and touches pass by it.
UIView *ApolloSnowMakeDriftMirror(CGFloat cornerRadius);

#if APOLLO_SIM_BUILD
// The simulator has no motion: tilts the drifts as the phone would, gravity
// along the bar from -1 to 1 (positive slides right). NAN goes back to none.
void ApolloSnowDebugSetTilt(double tilt);
#endif

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
