// ApolloHolidayTabIcons — Interface > Special > Holiday Tab Icons.
//
// Swaps the five tab icons for full-color holiday art drawn in code: a gift
// (Posts), a stocking (Inbox), a snowman (Profile), a magnifier with a
// candy-cane handle (Search) and a gear (Settings). Each has a light and a
// dark variant, so its outline follows Apollo's appearance.
//   - The items' image setters are wrapped: whatever Apollo installs is kept
//     as the original and the holiday icon goes in instead, so Apollo's own
//     refreshes can't put its icons back. Turning the setting off restores
//     the originals.
//   - Classic bar: unselected tabs get a faded copy so the selected tab
//     stands out.
//   - Liquid Glass: the selection bubble marks the selected tab, so every tab
//     shows the full icon. iOS 26 grays unselected icons (its "monochromatic
//     treatment"); the profile picture icon's clamp in ApolloUserAvatars.xm
//     keeps that off these icons too.
//   - iPad Layout: the sidebar's rows show the icons too (its top tabs are
//     text only).
//   - The profile picture tab icon wins over the snowman.

#import "ApolloHolidayTabIcons.h"

#import <objc/runtime.h>

#import "ApolloCommon.h"
#import "ApolloDuoRail.h"
#import "ApolloState.h"
#import "UserDefaultConstants.h"
#import "ipad/ApolloPaneSidebar.h"

#define HolidayTabIconsLog(fmt, ...) ApolloLog(@"[HolidayTabIcons] " fmt, ##__VA_ARGS__)

// Apollo's tab order.
typedef NS_ENUM(NSInteger, ApolloHolidayTab) {
    ApolloHolidayTabPosts,
    ApolloHolidayTabInbox,
    ApolloHolidayTabProfile,
    ApolloHolidayTabSearch,
    ApolloHolidayTabSettings,
    ApolloHolidayTabCount,
};

// The profile picture icon's size.
static const CGFloat kApolloHolidayTabIconSide = 30.0;
// Apollo's tab assets. The iPad sidebar sizes its rows to the image, so a
// bigger one makes them taller than the Subreddits row.
static const CGFloat kApolloHolidaySidebarIconSide = 26.0;
static const CGFloat kApolloHolidayTabIconFadedAlpha = 0.5;

static char kApolloHolidayTabKey;                 // the tab index of an item this module manages
static char kApolloHolidayOriginalImageKey;
static char kApolloHolidayOriginalSelectedImageKey;
static char kApolloHolidayImageKey;               // marks images drawn here
static char kApolloHolidayClassicStyleKey;        // the appearance an item's classic icons were drawn for

// The bitmaps behind every icon. UIKit hands out copies of what it is given
// (the asset's dark variant, UITabBarItem's getters), which drop the mark but
// share the bitmap, so an item's image is ours when its CGImage is one of these.
static NSHashTable *sApolloHolidayBitmaps;

#pragma mark - Drawing

static UIColor *ApolloHolidayColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

static void ApolloHolidayPaint(UIBezierPath *path, UIColor *fill, UIColor *stroke, CGFloat width) {
    if (fill) {
        [fill setFill];
        [path fill];
    }
    if (stroke) {
        path.lineWidth = width;
        [stroke setStroke];
        [path stroke];
    }
}

static UIBezierPath *ApolloHolidayCircle(CGFloat x, CGFloat y, CGFloat radius) {
    return [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - radius, y - radius, radius * 2, radius * 2)];
}

// Each icon draws on a 40 x 40 grid.
static void ApolloHolidayDrawGift(UIColor *outline) {
    UIColor *red = ApolloHolidayColor(0xE24B4A);
    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(7, 15, 26, 20) cornerRadius:2], red, outline, 2);
    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 11, 30, 7) cornerRadius:2], red, outline, 2);
    ApolloHolidayPaint([UIBezierPath bezierPathWithRect:CGRectMake(17.5, 11, 5, 24)], ApolloHolidayColor(0x639922), nil, 0);

    UIBezierPath *bow = [UIBezierPath bezierPath];
    [bow moveToPoint:CGPointMake(20, 11)];
    [bow addCurveToPoint:CGPointMake(20, 11) controlPoint1:CGPointMake(14, 3) controlPoint2:CGPointMake(9, 8)];
    [bow addCurveToPoint:CGPointMake(20, 11) controlPoint1:CGPointMake(31, 8) controlPoint2:CGPointMake(26, 3)];
    bow.lineJoinStyle = kCGLineJoinRound;
    ApolloHolidayPaint(bow, ApolloHolidayColor(0x97C459), outline, 1.8);
}

static void ApolloHolidayDrawStocking(UIColor *outline) {
    UIBezierPath *sock = [UIBezierPath bezierPath];
    [sock moveToPoint:CGPointMake(14, 11)];
    [sock addLineToPoint:CGPointMake(26, 11)];
    [sock addLineToPoint:CGPointMake(26, 24)];
    [sock addLineToPoint:CGPointMake(22, 33)];
    [sock addCurveToPoint:CGPointMake(9, 31) controlPoint1:CGPointMake(20, 37) controlPoint2:CGPointMake(10, 37)];
    [sock addCurveToPoint:CGPointMake(14, 23) controlPoint1:CGPointMake(8, 27) controlPoint2:CGPointMake(11, 25)];
    [sock closePath];
    sock.lineJoinStyle = kCGLineJoinRound;
    ApolloHolidayPaint(sock, ApolloHolidayColor(0xE24B4A), outline, 2);

    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(12, 5, 16, 7) cornerRadius:3],
                       UIColor.whiteColor, outline, 2);

    UIBezierPath *heel = [UIBezierPath bezierPath];
    [heel moveToPoint:CGPointMake(14, 28)];
    [heel addCurveToPoint:CGPointMake(19, 31) controlPoint1:CGPointMake(13, 31) controlPoint2:CGPointMake(17, 33)];
    heel.lineCapStyle = kCGLineCapRound;
    ApolloHolidayPaint(heel, nil, UIColor.whiteColor, 2);
}

static void ApolloHolidayDrawSnowman(UIColor *outline) {
    UIColor *coal = ApolloHolidayColor(0x2C2C2A);
    ApolloHolidayPaint(ApolloHolidayCircle(20, 27, 9), UIColor.whiteColor, outline, 2);
    ApolloHolidayPaint(ApolloHolidayCircle(20, 15, 7), UIColor.whiteColor, outline, 2);

    // The outline keeps the black hat visible on a dark bar.
    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(16, 1, 8, 5.5) cornerRadius:1], coal, outline, 1.2);
    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(14, 5.5, 12, 3) cornerRadius:1], coal, outline, 1.2);

    ApolloHolidayPaint(ApolloHolidayCircle(17.5, 14, 1.1), coal, nil, 0);
    ApolloHolidayPaint(ApolloHolidayCircle(22.5, 14, 1.1), coal, nil, 0);

    UIBezierPath *nose = [UIBezierPath bezierPath];
    [nose moveToPoint:CGPointMake(20, 16)];
    [nose addLineToPoint:CGPointMake(26, 17.5)];
    [nose addLineToPoint:CGPointMake(20, 18)];
    [nose closePath];
    ApolloHolidayPaint(nose, ApolloHolidayColor(0xEF9F27), nil, 0);

    ApolloHolidayPaint([UIBezierPath bezierPathWithRoundedRect:CGRectMake(13, 20.5, 14, 3) cornerRadius:1.5],
                       ApolloHolidayColor(0x378ADD), nil, 0);
    ApolloHolidayPaint(ApolloHolidayCircle(20, 27, 1), coal, nil, 0);
    ApolloHolidayPaint(ApolloHolidayCircle(20, 31, 1), coal, nil, 0);
}

static void ApolloHolidayDrawSearch(UIColor *outline) {
    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(23, 23)];
    [handle addLineToPoint:CGPointMake(34, 34)];
    handle.lineCapStyle = kCGLineCapRound;
    ApolloHolidayPaint(handle, nil, outline, 7.6);
    ApolloHolidayPaint(handle, nil, UIColor.whiteColor, 6);

    UIBezierPath *stripes = [handle copy];
    stripes.lineCapStyle = kCGLineCapButt;
    CGFloat dashes[] = { 2.5, 2.5 };
    [stripes setLineDash:dashes count:2 phase:0];
    ApolloHolidayPaint(stripes, nil, ApolloHolidayColor(0xE24B4A), 6);

    ApolloHolidayPaint(ApolloHolidayCircle(16, 16, 10), ApolloHolidayColor(0xE6F1FB), outline, 2.5);

    UIBezierPath *glint = [UIBezierPath bezierPath];
    [glint moveToPoint:CGPointMake(11, 13)];
    [glint addCurveToPoint:CGPointMake(17, 9) controlPoint1:CGPointMake(12, 10) controlPoint2:CGPointMake(15, 9)];
    glint.lineCapStyle = kCGLineCapRound;
    ApolloHolidayPaint(glint, nil, UIColor.whiteColor, 2);
}

static void ApolloHolidayDrawGear(UIColor *outline) {
    const CGPoint center = CGPointMake(20, 20);
    const CGFloat tipRadius = 13.5, rootRadius = 10.5;
    const NSInteger teeth = 8;
    const CGFloat tipHalfAngle = 0.20, rootHalfAngle = 0.28;   // radians

    UIBezierPath *gear = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < teeth; i++) {
        CGFloat angle = i * 2 * M_PI / teeth - M_PI_2;
        CGFloat start = angle - rootHalfAngle;
        CGPoint root = CGPointMake(center.x + rootRadius * cos(start), center.y + rootRadius * sin(start));
        if (i == 0) [gear moveToPoint:root];
        else [gear addLineToPoint:root];
        CGFloat tipStart = angle - tipHalfAngle;
        [gear addLineToPoint:CGPointMake(center.x + tipRadius * cos(tipStart), center.y + tipRadius * sin(tipStart))];
        [gear addArcWithCenter:center radius:tipRadius startAngle:tipStart endAngle:angle + tipHalfAngle clockwise:YES];
        CGFloat end = angle + rootHalfAngle;
        [gear addLineToPoint:CGPointMake(center.x + rootRadius * cos(end), center.y + rootRadius * sin(end))];
        CGFloat next = (i + 1) * 2 * M_PI / teeth - M_PI_2 - rootHalfAngle;
        [gear addArcWithCenter:center radius:rootRadius startAngle:end endAngle:next clockwise:YES];
    }
    [gear closePath];
    gear.lineJoinStyle = kCGLineJoinRound;
    ApolloHolidayPaint(gear, ApolloHolidayColor(0x639922), outline, 1.6);
    ApolloHolidayPaint(ApolloHolidayCircle(center.x, center.y, 4), UIColor.whiteColor, outline, 1.5);
}

static UIImage *ApolloHolidayRender(ApolloHolidayTab tab, UIColor *outline, BOOL faded, CGFloat side) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        CGContextScaleCTM(cg, side / 40.0, side / 40.0);
        if (faded) {
            CGContextSetAlpha(cg, kApolloHolidayTabIconFadedAlpha);
            CGContextBeginTransparencyLayer(cg, NULL);
        }
        switch (tab) {
            case ApolloHolidayTabPosts: ApolloHolidayDrawGift(outline); break;
            case ApolloHolidayTabInbox: ApolloHolidayDrawStocking(outline); break;
            case ApolloHolidayTabProfile: ApolloHolidayDrawSnowman(outline); break;
            case ApolloHolidayTabSearch: ApolloHolidayDrawSearch(outline); break;
            case ApolloHolidayTabSettings: ApolloHolidayDrawGear(outline); break;
            default: break;
        }
        if (faded) CGContextEndTransparencyLayer(cg);
    }];
    image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    objc_setAssociatedObject(image, &kApolloHolidayImageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return image;
}

// A tab's icon, drawn once per variant. Main thread only. With
// UIUserInterfaceStyleUnspecified it is one image holding both variants, which
// the Liquid Glass bar resolves itself; the classic bar shows whatever variant
// it is handed, so it gets the one for its current appearance.
static UIImage *ApolloHolidayIconOfSide(ApolloHolidayTab tab, BOOL faded, UIUserInterfaceStyle style, CGFloat side) {
    static NSMutableDictionary<NSNumber *, NSArray<UIImage *> *> *icons;
    if (!icons) icons = [NSMutableDictionary dictionary];
    NSNumber *key = @(side * 100 + tab * 2 + (faded ? 1 : 0));
    NSArray<UIImage *> *variants = icons[key];   // light, dark, both
    if (!variants) {
        UIImage *lightImage = ApolloHolidayRender(tab, ApolloHolidayColor(0x1C1C1E), faded, side);
        UIImage *darkImage = ApolloHolidayRender(tab, ApolloHolidayColor(0xF2F2F7), faded, side);
        // Without the display scale in the traits the asset hands the image back at 1x.
        UITraitCollection *scale = [UITraitCollection traitCollectionWithDisplayScale:lightImage.scale];
        UITraitCollection *light = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
            scale, [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight] ]];
        UITraitCollection *dark = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
            scale, [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark] ]];
        UIImageAsset *asset = [[UIImageAsset alloc] init];
        [asset registerImage:lightImage withTraitCollection:light];
        [asset registerImage:darkImage withTraitCollection:dark];
        UIImage *both = [asset imageWithTraitCollection:light];
        objc_setAssociatedObject(both, &kApolloHolidayImageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        if (!sApolloHolidayBitmaps) sApolloHolidayBitmaps = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        [sApolloHolidayBitmaps addObject:(__bridge id)lightImage.CGImage];
        [sApolloHolidayBitmaps addObject:(__bridge id)darkImage.CGImage];
        variants = @[ lightImage, darkImage, both ];
        icons[key] = variants;
        HolidayTabIconsLog(@"drew tab %ld%@ at %.0f pt", (long)tab, faded ? @" faded" : @"", side);
    }
    switch (style) {
        case UIUserInterfaceStyleLight: return variants[0];
        case UIUserInterfaceStyleDark: return variants[1];
        default: return variants[2];
    }
}

static UIImage *ApolloHolidayIcon(ApolloHolidayTab tab, BOOL faded, UIUserInterfaceStyle style) {
    return ApolloHolidayIconOfSide(tab, faded, style, kApolloHolidayTabIconSide);
}

// The appearance the classic bar's icons are drawn for.
static UIUserInterfaceStyle ApolloHolidayClassicBarStyle(void) {
    UITabBarController *tabs = (UITabBarController *)ApolloMainTabBarController();
    UIUserInterfaceStyle style = [tabs isKindOfClass:UITabBarController.class]
        ? tabs.tabBar.traitCollection.userInterfaceStyle
        : UITraitCollection.currentTraitCollection.userInterfaceStyle;
    return style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

#pragma mark - Items

static NSNumber *ApolloHolidayItemTab(UITabBarItem *item) {
    return item ? objc_getAssociatedObject(item, &kApolloHolidayTabKey) : nil;
}

// The profile picture icon (ApolloUserAvatars.xm) owns the item while it shows.
static BOOL ApolloHolidayItemShowsAvatar(UITabBarItem *item) {
    return [objc_getAssociatedObject(item, @selector(apollo_profileTabAvatarIconActive)) boolValue];
}

BOOL ApolloHolidayTabIconsImageIsOurs(UIImage *image) {
    return image && [objc_getAssociatedObject(image, &kApolloHolidayImageKey) boolValue];
}

// Also catches a copy UIKit made of one of our icons. Only for tab items: the
// image view hot path reads the mark alone.
static BOOL ApolloHolidayImageComesFromUs(UIImage *image) {
    if (!image) return NO;
    if (ApolloHolidayTabIconsImageIsOurs(image)) return YES;
    CGImageRef bitmap = sApolloHolidayBitmaps.count ? image.CGImage : NULL;
    return bitmap && [sApolloHolidayBitmaps containsObject:(__bridge id)bitmap];
}

BOOL ApolloHolidayTabIconsShowOnItem(UITabBarItem *item) {
    return sHolidayTabIconsEnabled && ApolloHolidayItemTab(item) && !ApolloHolidayItemShowsAvatar(item);
}

UIImage *ApolloHolidayTabIconsGlassImageForItem(UITabBarItem *item) {
    if (!IsLiquidGlass() || !ApolloHolidayTabIconsShowOnItem(item)) return nil;
    return ApolloHolidayIcon((ApolloHolidayTab)ApolloHolidayItemTab(item).integerValue, NO, UIUserInterfaceStyleUnspecified);
}

// What an item's image setter installs: the holiday icon while it shows,
// otherwise Apollo's image, which is remembered as it arrives.
static UIImage *ApolloHolidayImageForSetter(UITabBarItem *item, UIImage *image, BOOL selected) {
    NSNumber *tab = ApolloHolidayItemTab(item);
    if (!tab || ApolloHolidayItemShowsAvatar(item)) return image;

    const void *key = selected ? &kApolloHolidayOriginalSelectedImageKey : &kApolloHolidayOriginalImageKey;
    BOOL ours = ApolloHolidayImageComesFromUs(image);
    if (!ours) objc_setAssociatedObject(item, key, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (sHolidayTabIconsEnabled) {
        if (IsLiquidGlass()) return ApolloHolidayIcon((ApolloHolidayTab)tab.integerValue, NO, UIUserInterfaceStyleUnspecified);
        UIUserInterfaceStyle style = ApolloHolidayClassicBarStyle();
        objc_setAssociatedObject(item, &kApolloHolidayClassicStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return ApolloHolidayIcon((ApolloHolidayTab)tab.integerValue, !selected, style);
    }
    // Off: never leave a holiday icon behind (the profile picture icon can
    // hand one back when it restores what it replaced).
    if (!ours) return image;
    UIImage *original = objc_getAssociatedObject(item, key);
    if (!original && !selected) HolidayTabIconsLog(@"no original image to restore for tab %@", tab);
    return original;
}

// iPad Layout's sidebar tabs report no viewControllers; the pane keeps
// Apollo's five roots.
static void ApolloHolidaySyncTabBarController(UITabBarController *tabs, NSString *reason) {
    if (![tabs isKindOfClass:UITabBarController.class]) return;
    NSArray<UIViewController *> *controllers = ApolloPaneSidebarRootControllers(tabs) ?: tabs.viewControllers;
    if (controllers.count != ApolloHolidayTabCount) {
        HolidayTabIconsLog(@"skipped (%@): %lu tabs", reason, (unsigned long)controllers.count);
        return;
    }

    NSUInteger changed = 0;
    for (NSInteger index = 0; index < ApolloHolidayTabCount; index++) {
        UITabBarItem *item = controllers[index].tabBarItem;
        if (!item) continue;
        if (!ApolloHolidayItemTab(item)) {
            if (!sHolidayTabIconsEnabled) continue;
            objc_setAssociatedObject(item, &kApolloHolidayTabKey, @(index), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL wantsOurs = ApolloHolidayTabIconsShowOnItem(item);
        BOOL styleChanged = wantsOurs && !IsLiquidGlass() &&
            [objc_getAssociatedObject(item, &kApolloHolidayClassicStyleKey) integerValue] != ApolloHolidayClassicBarStyle();
        if (styleChanged ||
            ApolloHolidayImageComesFromUs(item.image) != wantsOurs ||
            ApolloHolidayImageComesFromUs(item.selectedImage) != wantsOurs) {
            // The setter hooks below swap the icons in or back out.
            item.image = item.image;
            item.selectedImage = item.selectedImage;
            changed++;
        }
        // Also when nothing changed: a rebuilt sidebar copied the tab bar's size.
        ApolloPaneSidebarSetTabImage(item, wantsOurs
            ? ApolloHolidayIconOfSide((ApolloHolidayTab)ApolloHolidayItemTab(item).integerValue, NO,
                                      UIUserInterfaceStyleUnspecified, kApolloHolidaySidebarIconSide)
            : item.image);
    }
    if (changed) {
        ApolloDuoRailRefreshGlyphs();
        HolidayTabIconsLog(@"%@: %@ on %lu tab(s)", reason, sHolidayTabIconsEnabled ? @"installed" : @"restored", (unsigned long)changed);
    }
}

// Every window's tab bar: an iPad can have several.
static void ApolloHolidaySyncTabBars(NSString *reason) {
    NSMutableArray<UIViewController *> *synced = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIViewController *tabs = ApolloMainTabBarControllerForScene((UIWindowScene *)scene);
        if (!tabs || [synced indexOfObjectIdenticalTo:tabs] != NSNotFound) continue;
        [synced addObject:tabs];
        ApolloHolidaySyncTabBarController((UITabBarController *)tabs, reason);
    }
}

void ApolloHolidayTabIconsApplyToTabBarController(UITabBarController *tabs) {
    if (sHolidayTabIconsEnabled) ApolloHolidaySyncTabBarController(tabs, @"tabs rebuilt");
}

void ApolloHolidayTabIconsSetEnabled(BOOL enabled) {
    if (sHolidayTabIconsEnabled == enabled) return;
    sHolidayTabIconsEnabled = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:UDKeyHolidayTabIconsEnabled];
    ApolloHolidaySyncTabBars(@"setting changed");
}

#pragma mark - Hooks

%hook UITabBarItem

- (void)setImage:(UIImage *)image {
    %orig(ApolloHolidayImageForSetter((UITabBarItem *)self, image, NO));
}

- (void)setSelectedImage:(UIImage *)selectedImage {
    %orig(ApolloHolidayImageForSetter((UITabBarItem *)self, selectedImage, YES));
}

%end

%hook UITabBar

// The main tab bar arriving, and new items (Apollo can replace a tab's item).
- (void)didMoveToWindow {
    %orig;
    if (!sHolidayTabIconsEnabled || !((UIView *)self).window) return;
    dispatch_async(dispatch_get_main_queue(), ^{ ApolloHolidaySyncTabBars(@"tab bar in window"); });
}

- (void)setItems:(NSArray<UITabBarItem *> *)items animated:(BOOL)animated {
    %orig;
    if (!sHolidayTabIconsEnabled) return;
    dispatch_async(dispatch_get_main_queue(), ^{ ApolloHolidaySyncTabBars(@"items changed"); });
}

// The classic bar keeps the variant it was handed: redraw on a light/dark switch.
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    %orig;
    if (!sHolidayTabIconsEnabled || IsLiquidGlass()) return;
    if (previousTraitCollection.userInterfaceStyle == ((UIView *)self).traitCollection.userInterfaceStyle) return;
    dispatch_async(dispatch_get_main_queue(), ^{ ApolloHolidaySyncTabBars(@"appearance changed"); });
}

%end

%ctor {
    %init;
    HolidayTabIconsLog(@"module loaded (%@)", sHolidayTabIconsEnabled ? @"on" : @"off");
}
