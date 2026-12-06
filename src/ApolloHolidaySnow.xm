// Holiday Snow (Interface > Special): light snowfall over the whole app and a
// cap of snow on the tab bar, drawn by ApolloSnow. Each has its own toggle,
// both default OFF.
//
// The snowfall is one touch-through view per app window, raised with a large
// zPosition so presented screens (added later as window subviews) stay under
// it without re-ordering subviews. It pauses while fullscreen media is up, in
// Low Power Mode and, inside ApolloSnow, with Reduce Motion on.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ApolloCommon.h"
#import "ApolloHolidaySnow.h"
#import "ApolloSnow.h"
#import "ApolloState.h"
#import "UserDefaultConstants.h"

NSString *const ApolloHolidaySnowChangedNotification = @"ApolloHolidaySnowChangedNotification";

// Sparser than the What's New sheet: it sits over content people are reading.
static const CGFloat kApolloHolidaySnowDensity = 0.1;
static const uint32_t kApolloHolidaySnowCapSeed = 1225;

static char kApolloHolidaySnowfallKey;
static char kApolloHolidaySnowCapKey;
static char kApolloHolidaySnowPillCapsKey;
static char kApolloHolidaySnowButtonCapKey;
// On a Liquid Glass tab bar platter: its cap. On the bar: the platters capped.
static char kApolloHolidaySnowPlatterCapKey;
static char kApolloHolidaySnowBarPlattersKey;
// On the bar: the cap that slides between platters while one morphs into the
// other, and the platters that were showing at the last sync.
static char kApolloHolidaySnowMorphCapKey;
static char kApolloHolidaySnowShownPlattersKey;

static Class sApolloHolidaySnowPlatterClass;
// iOS 27's floating tab rail (the iPhone Duo's sidebar tabs) draws its capsule
// here, outside the UITabBar.
static Class sApolloHolidaySnowRailPlatterClass;
// MediaViewerControllers on screen; weak so a leaked count can't pin snow off.
static NSHashTable *sApolloHolidaySnowMediaViewers;
// Buttons capped by ApolloHolidaySnowSyncRailButton (the profile rail buttons
// and sidebar buttons); weak, so a toggle can reach them.
static NSHashTable *sApolloHolidaySnowRailButtons;

static BOOL ApolloHolidaySnowShouldFall(void) {
    if (!sHolidaySnowfallEnabled) return NO;
    if (NSProcessInfo.processInfo.isLowPowerModeEnabled) return NO;
    return sApolloHolidaySnowMediaViewers.count == 0;
}

// App content windows only: no keyboard, text-effects or alert windows.
static BOOL ApolloHolidaySnowWindowEligible(UIWindow *window) {
    if (!window || window.hidden || !window.rootViewController) return NO;
    if (window.windowLevel != UIWindowLevelNormal) return NO;
    NSString *name = NSStringFromClass(window.class);
    return ![name containsString:@"Keyboard"] && ![name containsString:@"TextEffects"];
}

static void ApolloHolidaySnowSyncWindow(UIWindow *window) {
    UIView *snow = objc_getAssociatedObject(window, &kApolloHolidaySnowfallKey);
    if (!sHolidaySnowfallEnabled || !ApolloHolidaySnowWindowEligible(window)) {
        if (snow) {
            ApolloSnowStopSnowfall(snow);
            [snow removeFromSuperview];
            objc_setAssociatedObject(window, &kApolloHolidaySnowfallKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!snow) {
        snow = ApolloSnowMakeSnowfallView();
        snow.frame = window.bounds;
        snow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        snow.layer.zPosition = 10000;
        ApolloSnowSetSnowfallDensity(snow, kApolloHolidaySnowDensity);
        [window addSubview:snow];
        objc_setAssociatedObject(window, &kApolloHolidaySnowfallKey, snow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApolloLog(@"[HolidaySnow] Snowfall added to %@", NSStringFromClass(window.class));
    }
    if (ApolloHolidaySnowShouldFall()) {
        ApolloSnowStartSnowfall(snow);
    } else {
        ApolloSnowStopSnowfall(snow);
    }
}

static void ApolloHolidaySnowSyncAllWindows(void) {
    for (UIWindow *window in ApolloAllWindows()) ApolloHolidaySnowSyncWindow(window);
}

static UIView *ApolloHolidaySnowFindView(UIView *root, Class cls) {
    if (!cls) return nil;
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:cls]) return sub;
        UIView *found = ApolloHolidaySnowFindView(sub, cls);
        if (found) return found;
    }
    return nil;
}

static void ApolloHolidaySnowCollectViews(UIView *root, Class cls, NSMutableArray<UIView *> *found) {
    if (!cls) return;
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:cls]) {
            [found addObject:sub];
        } else {
            ApolloHolidaySnowCollectViews(sub, cls, found);
        }
    }
}

// The floating rail's capsule (iOS 27's sidebar tabs on the iPhone Duo), when it's up.
static UIView *ApolloHolidaySnowFindRail(UITabBarController *controller) {
    UIView *rail = ApolloHolidaySnowFindView(controller.view, sApolloHolidaySnowRailPlatterClass);
    if (rail && !rail.hidden && rail.window && CGRectGetWidth(rail.bounds) > 0) return rail;
    return nil;
}

static void ApolloHolidaySnowSyncTabBar(UITabBarController *controller);

// The controller whose tabs are on the floating rail, and whether a rail sync
// is already queued.
static __weak UITabBarController *sApolloHolidaySnowRailController;
static BOOL sApolloHolidaySnowRailSyncQueued;

static void ApolloHolidaySnowQueueRailSync(void) {
    if (sApolloHolidaySnowRailSyncQueued || !sHolidaySnowCapEnabled || !sApolloHolidaySnowRailController) return;
    sApolloHolidaySnowRailSyncQueued = YES;
    // Outside the layout pass: adding a cap lays the pill out again.
    dispatch_async(dispatch_get_main_queue(), ^{
        sApolloHolidaySnowRailSyncQueued = NO;
        UITabBarController *controller = sApolloHolidaySnowRailController;
        if (controller && sHolidaySnowCapEnabled) ApolloHolidaySnowSyncTabBar(controller);
    });
}

// Runs after: after every -layoutSubviews of cls, swizzled in place. Used for
// UIKit's private bar containers, which have no public hook.
static void ApolloHolidaySnowAfterLayout(Class cls, void (^after)(UIView *view)) {
    SEL sel = @selector(layoutSubviews);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return;
    IMP orig = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(UIView *view) {
        ((void (*)(id, SEL))orig)(view, sel);
        after(view);
    });
    // Add when the class only inherits layoutSubviews, so its superclass stays as is.
    if (!class_addMethod(cls, sel, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
    ApolloLog(@"[HolidaySnow] Watching %@ layout", NSStringFromClass(cls));
}

// Pills come and go with navigation (the back button appears on a pushed
// screen) without the tab bar controller laying out again, but the floating bar
// container that holds them does. Its class is private, so hook it once found.
static void ApolloHolidaySnowWatchRailHost(UIView *host) {
    static Class watched;
    if (watched) return;
    watched = host.class;
    ApolloHolidaySnowAfterLayout(watched, ^(__unused UIView *view) { ApolloHolidaySnowQueueRailSync(); });
}

// The rail's other glass pills (the Duo's back button and trophy/••• pill):
// views of the same glass interaction class as the one holding the tab rail,
// inside the same floating bar container.
static NSArray<UIView *> *ApolloHolidaySnowRailPills(UIView *rail) {
    Class glassClass = Nil;
    UIView *glass = nil;
    UIView *host = nil;
    for (UIView *view = rail.superview; view; view = view.superview) {
        NSString *name = NSStringFromClass(view.class);
        if (!glass && [name containsString:@"GlassInteractionView"]) {
            glass = view;
            glassClass = view.class;
        } else if (glass && [name containsString:@"FloatingBarContainer"]) {
            host = view;
            break;
        }
    }
    if (!host) return @[];
    ApolloHolidaySnowWatchRailHost(host);
    NSMutableArray<UIView *> *pills = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:host];
    while (queue.count) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        for (UIView *sub in view.subviews) {
            if (sub.class == glassClass && sub != glass) {
                if (!sub.hidden && sub.alpha > 0.01 && CGRectGetWidth(sub.bounds) > 0 && sub.superview) [pills addObject:sub];
            } else {
                [queue addObject:sub];
            }
        }
    }
    return pills;
}

static void ApolloHolidaySnowRemovePillCaps(UITabBar *bar) {
    NSArray<UIView *> *caps = objc_getAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey);
    for (UIView *cap in caps) {
        UIView *pill = ApolloSnowCapTarget(cap);
        if (pill && objc_getAssociatedObject(pill, &kApolloHolidaySnowButtonCapKey) == cap) {
            objc_setAssociatedObject(pill, &kApolloHolidaySnowButtonCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [cap removeFromSuperview];
    }
    objc_setAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Caps each rail pill; rebuilt when the set of pills changes, re-placed on
// every sync. Each cap sits beside its pill, above it, rather than inside: on
// device the glass draws over anything inside it.
static void ApolloHolidaySnowSyncRailPills(UITabBar *bar, UIView *rail) {
    NSArray<UIView *> *pills = ApolloHolidaySnowRailPills(rail);
    NSArray<UIView *> *caps = objc_getAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey);
    BOOL same = caps.count == pills.count;
    for (NSUInteger i = 0; same && i < caps.count; i++) {
        same = ApolloSnowCapTarget(caps[i]) == pills[i];
    }
    if (same) {
        for (NSUInteger i = 0; i < caps.count; i++) {
            UIView *cap = caps[i], *pill = pills[i];
            if (cap.superview != pill.superview) [pill.superview addSubview:cap];
            ApolloSnowPlaceCap(cap, pill);
        }
        return;
    }
    ApolloHolidaySnowRemovePillCaps(bar);
    NSMutableArray<UIView *> *newCaps = [NSMutableArray array];
    uint32_t seed = kApolloHolidaySnowCapSeed;
    for (UIView *pill in pills) {
        UIView *cap = ApolloSnowMakeFloatingCap(-1, NO, ++seed);
        cap.layer.zPosition = 1000;
        [pill.superview addSubview:cap];
        ApolloSnowPlaceCap(cap, pill);
        objc_setAssociatedObject(pill, &kApolloHolidaySnowButtonCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [newCaps addObject:cap];
        ApolloLog(@"[HolidaySnow] Rail pill cap added (%.0fx%.0f)", CGRectGetWidth(pill.bounds), CGRectGetHeight(pill.bounds));
    }
    objc_setAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey, newCaps, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void ApolloHolidaySnowRemoveBarCap(UITabBar *bar) {
    [objc_getAssociatedObject(bar, &kApolloHolidaySnowCapKey) removeFromSuperview];
    objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void ApolloHolidaySnowRemoveMorphCap(UITabBar *bar) {
    [objc_getAssociatedObject(bar, &kApolloHolidaySnowMorphCapKey) removeFromSuperview];
    objc_setAssociatedObject(bar, &kApolloHolidaySnowMorphCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, &kApolloHolidaySnowShownPlattersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// While the full bar and its pill morph into each other (Hide Style Left or
// Right), UIKit shows both platters for most of a second and fades the incoming
// one's contents, our cap included, in only at the end. For that stretch one cap
// on the bar slides from the outgoing platter onto the incoming one, and the
// platters' own caps step aside.
static void ApolloHolidaySnowSyncMorph(UITabBar *bar, NSArray<UIView *> *platters) {
    NSMutableArray<UIView *> *shown = [NSMutableArray array];
    for (UIView *platter in platters) {
        if (!platter.hidden && platter.alpha > 0.01) [shown addObject:platter];
    }
    NSHashTable *before = objc_getAssociatedObject(bar, &kApolloHolidaySnowShownPlattersKey);
    UIView *morph = objc_getAssociatedObject(bar, &kApolloHolidaySnowMorphCapKey);
    if (shown.count < 2) {
        if (morph) {
            [morph removeFromSuperview];
            objc_setAssociatedObject(bar, &kApolloHolidaySnowMorphCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *platter in platters) {
            ((UIView *)objc_getAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey)).alpha = 1;
        }
    } else {
        // The platter that just appeared is the one the bar is turning into.
        UIView *incoming = nil, *outgoing = nil;
        for (UIView *platter in shown) {
            if (![before containsObject:platter]) incoming = platter;
            else outgoing = platter;
        }
        if (!incoming) incoming = ApolloSnowCapTarget(morph) ?: shown.lastObject;
        for (UIView *platter in platters) {
            ((UIView *)objc_getAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey)).alpha = 0;
        }
        if (!morph) {
            morph = ApolloSnowMakeFloatingCap(-1, NO, kApolloHolidaySnowCapSeed);
            morph.layer.zPosition = 1000;
            [bar addSubview:morph];
            ApolloSnowPlaceCap(morph, outgoing ?: incoming);
            objc_setAssociatedObject(bar, &kApolloHolidaySnowMorphCapKey, morph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (ApolloSnowCapTarget(morph) != incoming) {
            [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{ ApolloSnowPlaceCap(morph, incoming); }
                             completion:nil];
        }
    }
    NSHashTable *now = [NSHashTable weakObjectsHashTable];
    for (UIView *platter in shown) [now addObject:platter];
    objc_setAssociatedObject(bar, &kApolloHolidaySnowShownPlattersKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Uncaps the platters this bar capped that aren't in keep.
static void ApolloHolidaySnowRemovePlatterCaps(UITabBar *bar, NSArray<UIView *> *keep) {
    NSHashTable *capped = objc_getAssociatedObject(bar, &kApolloHolidaySnowBarPlattersKey);
    for (UIView *platter in capped.allObjects) {
        if ([keep containsObject:platter]) continue;
        [objc_getAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey) removeFromSuperview];
        objc_setAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [capped removeObject:platter];
    }
}

// Puts the cap on the Liquid Glass platters, the floating rail, or along the
// top of a classic bar. Idempotent: a cap stays while its target does.
static void ApolloHolidaySnowSyncTabBar(UITabBarController *controller) {
    UITabBar *bar = controller.tabBar;
    if (!bar) return;
    if (!sHolidaySnowCapEnabled) {
        ApolloHolidaySnowRemoveBarCap(bar);
        ApolloHolidaySnowRemovePlatterCaps(bar, @[]);
        ApolloHolidaySnowRemovePillCaps(bar);
        ApolloHolidaySnowRemoveMorphCap(bar);
        return;
    }
    if (!IsLiquidGlass()) {
        UIView *cap = objc_getAssociatedObject(bar, &kApolloHolidaySnowCapKey);
        if (cap.superview == bar || bar.bounds.size.height <= 0) return;
        [cap removeFromSuperview];
        cap = ApolloSnowAddCap(bar, bar, 0, NO, kApolloHolidaySnowCapSeed);
        objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApolloLog(@"[HolidaySnow] Tab bar cap added (classic bar)");
        return;
    }

    // The bottom bar has two platters: the full bar and the small pill it
    // collapses into (Hide Style Left/Right). Only one shows at a time, so each
    // gets its own cap, which hides along with its platter.
    NSMutableArray<UIView *> *platters = [NSMutableArray array];
    ApolloHolidaySnowCollectViews(bar, sApolloHolidaySnowPlatterClass, platters);
    [platters filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *platter, __unused id bindings) {
        return platter.window != nil;
    }]];
    if (platters.count) {
        ApolloHolidaySnowRemoveBarCap(bar);
        ApolloHolidaySnowRemovePillCaps(bar);
        ApolloHolidaySnowRemovePlatterCaps(bar, platters);
        NSHashTable *capped = objc_getAssociatedObject(bar, &kApolloHolidaySnowBarPlattersKey);
        if (!capped) {
            capped = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(bar, &kApolloHolidaySnowBarPlattersKey, capped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *platter in platters) {
            if (objc_getAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey)) continue;
            if (platter.bounds.size.height <= 0) continue;  // not laid out yet
            UIView *cap = ApolloSnowAddCap(platter, platter, -1, NO, kApolloHolidaySnowCapSeed);
            objc_setAssociatedObject(platter, &kApolloHolidaySnowPlatterCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [capped addObject:platter];
            ApolloLog(@"[HolidaySnow] Tab bar cap added (%.0fx%.0f)",
                      CGRectGetWidth(platter.bounds), CGRectGetHeight(platter.bounds));
        }
        ApolloHolidaySnowSyncMorph(bar, platters);
        return;
    }

    // A platter that moved to the rail takes its cap with it; the rail has its own.
    ApolloHolidaySnowRemovePlatterCaps(bar, @[]);
    ApolloHolidaySnowRemoveMorphCap(bar);
    UIView *rail = ApolloHolidaySnowFindRail(controller);
    if (!rail) {
        // Not built yet (or hidden). The bare UITabBar is an invisible strip
        // here, so a cap on it would float in a corner; the next layout retries.
        ApolloHolidaySnowRemoveBarCap(bar);
        ApolloHolidaySnowRemovePillCaps(bar);
        return;
    }
    sApolloHolidaySnowRailController = controller;
    ApolloHolidaySnowSyncRailPills(bar, rail);
    // The cap lives inside the rail: UIKit moves platters between the bar and
    // the floating rail (the Duo's fold), and constraints from outside them
    // make that throw. Its superview says which one it's on.
    UIView *cap = objc_getAssociatedObject(bar, &kApolloHolidaySnowCapKey);
    if (cap.superview == rail) return;
    [cap removeFromSuperview];
    // The narrow rail still gets the full-size mound, so its top is piled with
    // snow that drapes well down its sides.
    cap = ApolloSnowAddCap(rail, rail, -1, NO, kApolloHolidaySnowCapSeed);
    objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ApolloLog(@"[HolidaySnow] Rail cap added (%.0fx%.0f)", CGRectGetWidth(rail.bounds), CGRectGetHeight(rail.bounds));
}

static void ApolloHolidaySnowSyncTabBarsIn(UIViewController *vc) {
    if (!vc) return;
    if ([vc isKindOfClass:UITabBarController.class]) ApolloHolidaySnowSyncTabBar((UITabBarController *)vc);
    for (UIViewController *child in vc.childViewControllers) ApolloHolidaySnowSyncTabBarsIn(child);
}

void ApolloHolidaySnowSetSnowfallEnabled(BOOL enabled) {
    sHolidaySnowfallEnabled = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:UDKeyHolidaySnowfallEnabled];
    [NSNotificationCenter.defaultCenter postNotificationName:ApolloHolidaySnowChangedNotification object:nil];
}

void ApolloHolidaySnowSetCapEnabled(BOOL enabled) {
    sHolidaySnowCapEnabled = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:UDKeyHolidaySnowCapEnabled];
    [NSNotificationCenter.defaultCenter postNotificationName:ApolloHolidaySnowChangedNotification object:nil];
}

void ApolloHolidaySnowSyncRailButton(UIView *button) {
    if (!button) return;
    [sApolloHolidaySnowRailButtons addObject:button];
    UIView *cap = objc_getAssociatedObject(button, &kApolloHolidaySnowButtonCapKey);
    if (!sHolidaySnowCapEnabled) {
        if (cap) {
            [cap removeFromSuperview];
            objc_setAssociatedObject(button, &kApolloHolidaySnowButtonCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (cap) {
        // The cap follows its button by frame (layout calls this) and hides with it.
        cap.hidden = button.hidden;
        if (cap.superview != button.superview) [button.superview addSubview:cap];
        ApolloSnowPlaceCap(cap, button);
        return;
    }
    if (CGRectGetHeight(button.bounds) <= 0 || !button.superview) return;
    // Beside the button, above it, rather than inside: on device the glass
    // draws over anything inside it. Placed by frame, since constraints to a
    // UIButton throw off its own icon layout, and UIKit moves its platters.
    cap = ApolloSnowMakeFloatingCap(-1, NO, kApolloHolidaySnowCapSeed + 50 + (uint32_t)sApolloHolidaySnowRailButtons.count);
    cap.layer.zPosition = 1000;
    cap.hidden = button.hidden;
    [button.superview addSubview:cap];
    ApolloSnowPlaceCap(cap, button);
    objc_setAssociatedObject(button, &kApolloHolidaySnowButtonCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ApolloLog(@"[HolidaySnow] Rail button cap added (%@)", button.accessibilityLabel);
}

// The split view's sidebar button (Settings, Inbox, the profile on the Duo): a
// navigation bar platter showing the sidebar.left symbol. UIKit draws it, so it
// can only be told apart by that symbol.
static BOOL ApolloHolidaySnowShowsSidebarSymbol(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIImageView.class]) {
            UIImage *image = ((UIImageView *)sub).image;
            if (image.isSymbolImage && [image.description containsString:@"(system: sidebar.left)"]) return YES;
        }
        if (ApolloHolidaySnowShowsSidebarSymbol(sub)) return YES;
    }
    return NO;
}

static void ApolloHolidaySnowSyncSidebarButtonsIn(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) containsString:@"GlassInteractionView"]) {
            if (ApolloHolidaySnowShowsSidebarSymbol(sub)) {
                ApolloHolidaySnowSyncRailButton(sub);
            } else if (objc_getAssociatedObject(sub, &kApolloHolidaySnowButtonCapKey)) {
                // A reused platter that now shows another item.
                [objc_getAssociatedObject(sub, &kApolloHolidaySnowButtonCapKey) removeFromSuperview];
                objc_setAssociatedObject(sub, &kApolloHolidaySnowButtonCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [sApolloHolidaySnowRailButtons removeObject:sub];
            }
        } else {
            ApolloHolidaySnowSyncSidebarButtonsIn(sub);
        }
    }
}

// Navigation bar platter containers that laid out since the last sidebar scan.
static NSHashTable *sApolloHolidaySnowPendingNavContainers;

static void ApolloHolidaySnowQueueSidebarScan(UIView *container) {
    if (!sHolidaySnowCapEnabled) return;
    BOOL queued = sApolloHolidaySnowPendingNavContainers.count > 0;
    [sApolloHolidaySnowPendingNavContainers addObject:container];
    if (queued) return;
    // Outside the layout pass: adding a cap lays the platter out again.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray *containers = sApolloHolidaySnowPendingNavContainers.allObjects;
        [sApolloHolidaySnowPendingNavContainers removeAllObjects];
        if (!sHolidaySnowCapEnabled) return;
        for (UIView *view in containers) ApolloHolidaySnowSyncSidebarButtonsIn(view);
    });
}

static void ApolloHolidaySnowRefresh(void) {
    ApolloHolidaySnowSyncAllWindows();
    for (UIWindow *window in ApolloAllWindows()) ApolloHolidaySnowSyncTabBarsIn(window.rootViewController);
    for (UIView *button in sApolloHolidaySnowRailButtons.allObjects) ApolloHolidaySnowSyncRailButton(button);
    // Sidebar buttons are only scanned while the cap is on; catch up on the ones already up.
    if (sHolidaySnowCapEnabled) {
        for (UIWindow *window in ApolloAllWindows()) ApolloHolidaySnowSyncSidebarButtonsIn(window);
    }
}

%group ApolloHolidaySnowTabs
%hook _TtC6Apollo22ApolloTabBarController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!sHolidaySnowCapEnabled) return;
    UITabBarController *controller = (UITabBarController *)self;
    // Outside the layout pass: adding the cap lays the bar out again.
    dispatch_async(dispatch_get_main_queue(), ^{ ApolloHolidaySnowSyncTabBar(controller); });
}
%end
%end

// The bar collapses into its small pill and back (Hide Style) by laying out
// its platters, with no layout from the tab bar controller.
static BOOL sApolloHolidaySnowTabBarSyncQueued;

%group ApolloHolidaySnowBars
%hook UITabBar
- (void)layoutSubviews {
    %orig;
    if (!sHolidaySnowCapEnabled || sApolloHolidaySnowTabBarSyncQueued || !IsLiquidGlass()) return;
    id delegate = self.delegate;
    if (![delegate isKindOfClass:UITabBarController.class]) return;
    __weak UITabBarController *controller = delegate;
    sApolloHolidaySnowTabBarSyncQueued = YES;
    // Outside the layout pass: adding a cap lays the platter out again.
    dispatch_async(dispatch_get_main_queue(), ^{
        sApolloHolidaySnowTabBarSyncQueued = NO;
        UITabBarController *strongController = controller;
        if (strongController && sHolidaySnowCapEnabled) ApolloHolidaySnowSyncTabBar(strongController);
    });
}
%end

// A glass button opening its menu hands its glass over to the menu, but the
// button stays, so its cap would too: fade the cap out with the morph and back
// in once the menu has closed.
// The cap on a control, or on the rail pill holding it (the trophy/••• pill's
// bar buttons), so it hides while the control's menu is open: the glass morphs
// into the menu, and a cap left behind would float over nothing.
static UIView *ApolloHolidaySnowCapForMenuSource(UIView *control) {
    NSInteger depth = 0;
    for (UIView *view = control; view && depth < 10; view = view.superview, depth++) {
        UIView *cap = objc_getAssociatedObject(view, &kApolloHolidaySnowButtonCapKey);
        if (cap) return cap;
    }
    return nil;
}

static void ApolloHolidaySnowMenuWillShow(UIView *control, id<UIContextMenuInteractionAnimating> animator) {
    UIView *cap = ApolloHolidaySnowCapForMenuSource(control);
    if (!cap) return;
    if (animator) {
        [animator addAnimations:^{ cap.alpha = 0.0; }];
    } else {
        cap.alpha = 0.0;
    }
}

static void ApolloHolidaySnowMenuWillEnd(UIView *control, id<UIContextMenuInteractionAnimating> animator) {
    UIView *cap = ApolloHolidaySnowCapForMenuSource(control);
    if (!cap) return;
    void (^show)(void) = ^{
        [UIView animateWithDuration:0.2 animations:^{ cap.alpha = 1.0; }];
    };
    if (animator) {
        [animator addCompletion:show];
    } else {
        show();
    }
}

// UIButton has its own implementation of these; UIKit's bar buttons use UIControl's.
%hook UIButton
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    %orig;
    ApolloHolidaySnowMenuWillShow(self, animator);
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
       willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    %orig;
    ApolloHolidaySnowMenuWillEnd(self, animator);
}
%end

%hook UIControl
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    %orig;
    if (![self isKindOfClass:UIButton.class]) ApolloHolidaySnowMenuWillShow(self, animator);
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
       willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    %orig;
    if (![self isKindOfClass:UIButton.class]) ApolloHolidaySnowMenuWillEnd(self, animator);
}
%end
%end

%group ApolloHolidaySnowMedia
%hook _TtC6Apollo21MediaViewerController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [sApolloHolidaySnowMediaViewers addObject:(id)self];
    if (sHolidaySnowfallEnabled) ApolloHolidaySnowSyncAllWindows();
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [sApolloHolidaySnowMediaViewers removeObject:(id)self];
    if (sHolidaySnowfallEnabled) ApolloHolidaySnowSyncAllWindows();
}
%end
%end

%ctor {
    sApolloHolidaySnowMediaViewers = [NSHashTable weakObjectsHashTable];
    sApolloHolidaySnowRailButtons = [NSHashTable weakObjectsHashTable];
    sApolloHolidaySnowPendingNavContainers = [NSHashTable weakObjectsHashTable];
    Class navPlatterContainer = objc_getClass("UIKit.NavigationBarPlatterContainer");
    if (navPlatterContainer) ApolloHolidaySnowAfterLayout(navPlatterContainer, ^(UIView *view) { ApolloHolidaySnowQueueSidebarScan(view); });
    sApolloHolidaySnowPlatterClass = objc_getClass("UIKit._UITabBarPlatterView");
    sApolloHolidaySnowRailPlatterClass = objc_getClass("UIKit._UITabBarExpansionPlatterContainer");
    if (objc_getClass("_TtC6Apollo22ApolloTabBarController")) %init(ApolloHolidaySnowTabs);
    if (objc_getClass("_TtC6Apollo21MediaViewerController")) %init(ApolloHolidaySnowMedia);
    %init(ApolloHolidaySnowBars);

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    [center addObserverForName:ApolloHolidaySnowChangedNotification object:nil queue:main
                    usingBlock:^(__unused NSNotification *note) { ApolloHolidaySnowRefresh(); }];
    [center addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:main
                    usingBlock:^(NSNotification *note) {
        if (sHolidaySnowfallEnabled) ApolloHolidaySnowSyncWindow(note.object);
    }];
    [center addObserverForName:UISceneDidActivateNotification object:nil queue:main
                    usingBlock:^(__unused NSNotification *note) {
        if (sHolidaySnowfallEnabled || sHolidaySnowCapEnabled) ApolloHolidaySnowRefresh();
    }];
    [center addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil queue:main
                    usingBlock:^(__unused NSNotification *note) {
        if (sHolidaySnowfallEnabled) ApolloHolidaySnowSyncAllWindows();
    }];
    ApolloLog(@"[HolidaySnow] Loaded (platter class %@, rail platter class %@)",
              sApolloHolidaySnowPlatterClass ? @"found" : @"missing",
              sApolloHolidaySnowRailPlatterClass ? @"found" : @"missing");
}

