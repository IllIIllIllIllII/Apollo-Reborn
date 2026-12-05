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
static const CGFloat kApolloHolidaySnowDensity = 0.35;
static const uint32_t kApolloHolidaySnowCapSeed = 1225;

static char kApolloHolidaySnowfallKey;
static char kApolloHolidaySnowCapKey;
static char kApolloHolidaySnowPillCapsKey;
static char kApolloHolidaySnowButtonCapKey;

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

// The Liquid Glass capsule the tabs sit in: the bottom bar's platter, else the
// floating rail's. Nil on the classic bar.
static UIView *ApolloHolidaySnowFindPlatter(UITabBarController *controller) {
    if (!IsLiquidGlass()) return nil;
    UIView *platter = ApolloHolidaySnowFindView(controller.tabBar, sApolloHolidaySnowPlatterClass);
    if (platter) return platter;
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
    for (UIView *cap in caps) [cap removeFromSuperview];
    objc_setAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Caps each rail pill; rebuilt only when the set of pills changes.
static void ApolloHolidaySnowSyncRailPills(UITabBar *bar, UIView *rail) {
    NSArray<UIView *> *pills = ApolloHolidaySnowRailPills(rail);
    NSArray<UIView *> *caps = objc_getAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey);
    BOOL same = caps.count == pills.count;
    for (NSUInteger i = 0; same && i < caps.count; i++) {
        same = caps[i].superview == pills[i];
    }
    if (same) return;
    ApolloHolidaySnowRemovePillCaps(bar);
    NSMutableArray<UIView *> *newCaps = [NSMutableArray array];
    uint32_t seed = kApolloHolidaySnowCapSeed;
    for (UIView *pill in pills) {
        UIView *cap = ApolloSnowAddCap(pill, pill, -1, NO, ++seed);
        [newCaps addObject:cap];
        ApolloLog(@"[HolidaySnow] Rail pill cap added (%.0fx%.0f)", CGRectGetWidth(pill.bounds), CGRectGetHeight(pill.bounds));
    }
    objc_setAssociatedObject(bar, &kApolloHolidaySnowPillCapsKey, newCaps, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Puts the cap on the Liquid Glass platter, or along the top of a classic bar.
// Idempotent: a cap stays while its target is still in the bar.
static void ApolloHolidaySnowSyncTabBar(UITabBarController *controller) {
    UITabBar *bar = controller.tabBar;
    if (!bar) return;
    UIView *cap = objc_getAssociatedObject(bar, &kApolloHolidaySnowCapKey);
    if (!sHolidaySnowCapEnabled) {
        if (cap) {
            [cap removeFromSuperview];
            objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        ApolloHolidaySnowRemovePillCaps(bar);
        return;
    }
    UIView *platter = ApolloHolidaySnowFindPlatter(controller);
    if (IsLiquidGlass() && !platter) {
        // Not built yet (or hidden). The bare UITabBar is an invisible strip
        // here, so a cap on it would float in a corner; the next layout retries.
        [cap removeFromSuperview];
        objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApolloHolidaySnowRemovePillCaps(bar);
        return;
    }
    if ([platter isKindOfClass:sApolloHolidaySnowRailPlatterClass]) {
        sApolloHolidaySnowRailController = controller;
        ApolloHolidaySnowSyncRailPills(bar, platter);
    } else {
        ApolloHolidaySnowRemovePillCaps(bar);
    }
    UIView *target = platter ?: bar;
    if (target.bounds.size.height <= 0) return;  // not laid out yet
    // The cap lives inside its target: UIKit moves platters between the bar and
    // the floating rail (the Duo's fold), and constraints from outside them
    // make that throw.
    // A cap lives inside its target, so its superview says which one it's on.
    if (cap.superview == target) return;
    [cap removeFromSuperview];
    // Liquid Glass platters are capsules whose size changes as they minimize.
    // The Duo's narrow rail still gets the full-size mound, so its top is piled
    // with snow that drapes well down its sides.
    cap = ApolloSnowAddCap(target, target, platter ? -1 : 0, NO, kApolloHolidaySnowCapSeed);
    objc_setAssociatedObject(bar, &kApolloHolidaySnowCapKey, cap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ApolloLog(@"[HolidaySnow] Tab bar cap added (%@, %.0fx%.0f)", platter ? NSStringFromClass(platter.class) : @"bar",
              CGRectGetWidth(target.bounds), CGRectGetHeight(target.bounds));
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
    if (cap || CGRectGetHeight(button.bounds) <= 0) return;
    cap = ApolloSnowAddCap(button, button, -1, NO, kApolloHolidaySnowCapSeed + 50 + (uint32_t)sApolloHolidaySnowRailButtons.count);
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
