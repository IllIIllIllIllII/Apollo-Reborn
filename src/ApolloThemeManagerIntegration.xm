// ApolloThemeManagerIntegration.xm — settings entry point for the v2 Theme
// Manager. Repoints Apollo's native Appearance > Themes row to
// ApolloThemeManagerViewController, while the hub pushes filtered views of
// Apollo's native theme screen: the picker ("Apollo Themes"), the light/dark
// options, and the comments theme, each showing only its own sections.

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "ApolloThemeTokens.h"
#import "ApolloThemeCompiler.h"
#import "ApolloThemeStore.h"
#import "ApolloThemeRuntime.h"
#import "ApolloThemeManagerViewController.h"
#import "ApolloBoldPostTitles.h"
#import "ApolloCommon.h"
#import "ApolloDuoRail.h"
#import "settings/ApolloSettingsForm.h"
#import "settings/ApolloNewSettings.h"
#import "settings/ApolloSettingsTableViewController.h"
#import "ApolloState.h"
#import "ApolloSwiftRuntime.h"
#import "UserDefaultConstants.h"

static NSString * const kAppColorThemeKey = @"AppColorTheme";
static char kThemePickerHiddenBoopItemsKeys[2];
static char kThemePickerBoopRefreshScheduledKey;

static BOOL ApolloThemePickerUsesDuoRail(void) {
    if (!IsLiquidGlass()) return NO;
    UITabBarController *tabs = (UITabBarController *)ApolloMainTabBarController();
    UITabBar *tabBar = [tabs isKindOfClass:UITabBarController.class] ? tabs.tabBar : nil;
    return tabBar.window && !tabBar.hidden
        && CGRectGetWidth(tabBar.bounds) < 100.0
        && CGRectGetHeight(tabBar.bounds) > CGRectGetWidth(tabBar.bounds);
}

static BOOL ApolloThemePickerIsBoopButton(UIBarButtonItem *item) {
    SEL boop = NSSelectorFromString(@"boopBarButtonItemTappedWithSender:");
    return item.action == boop || [item.accessibilityLabel.lowercaseString containsString:@"boop"];
}

static void ApolloThemePickerUpdateBoopButton(UIViewController *controller) {
    if (!controller) return;
    BOOL usesRail = ApolloThemePickerUsesDuoRail();
    for (NSInteger side = 0; side < 2; side++) {
        BOOL rightSide = side == 1;
        NSArray<UIBarButtonItem *> *source = rightSide
            ? controller.navigationItem.rightBarButtonItems
            : controller.navigationItem.leftBarButtonItems;
        NSMutableArray<UIBarButtonItem *> *items;
        if (usesRail) {
            items = [NSMutableArray array];
            NSMutableDictionary<NSNumber *, UIBarButtonItem *> *removed = [NSMutableDictionary dictionary];
            [source enumerateObjectsUsingBlock:^(UIBarButtonItem *item, NSUInteger index, BOOL *stop) {
                if (ApolloThemePickerIsBoopButton(item)) removed[@(index)] = item;
                else [items addObject:item];
            }];
            if (!removed.count) continue;
            // Keep only removed items and their positions. A native replacement
            // becomes the saved item if Apollo rebuilds the bar while on the rail.
            objc_setAssociatedObject(controller, &kThemePickerHiddenBoopItemsKeys[side],
                                     removed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            NSDictionary<NSNumber *, UIBarButtonItem *> *removed =
                objc_getAssociatedObject(controller, &kThemePickerHiddenBoopItemsKeys[side]);
            if (!removed.count) continue;
            objc_setAssociatedObject(controller, &kThemePickerHiddenBoopItemsKeys[side],
                                     nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            BOOL nativeReplacement = NO;
            for (UIBarButtonItem *item in source) {
                if (ApolloThemePickerIsBoopButton(item)) nativeReplacement = YES;
            }
            if (nativeReplacement) continue;
            items = [source mutableCopy] ?: [NSMutableArray array];
            for (NSNumber *position in [removed.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                [items insertObject:removed[position] atIndex:MIN(position.unsignedIntegerValue, items.count)];
            }
        }
        if (rightSide) controller.navigationItem.rightBarButtonItems = items;
        else controller.navigationItem.leftBarButtonItems = items;
    }
}

static void ApolloThemePickerRestoreDuoTabMetrics(void) {
    if (!ApolloThemePickerUsesDuoRail()) return;
    UITabBarController *tabs = (UITabBarController *)ApolloMainTabBarController();
    UITabBar *tabBar = tabs.tabBar;
    void (^relayout)(void) = ^{
        ApolloDuoRailRefreshGlyphs();
        [tabBar setNeedsLayout];
        [tabBar.superview setNeedsLayout];
        [tabBar.superview layoutIfNeeded];
    };
    dispatch_async(dispatch_get_main_queue(), relayout);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), relayout);
}
static const void *kInjectedAppearanceCellKey = &kInjectedAppearanceCellKey;
static const void *kSettingsIconThemeCellKey = &kSettingsIconThemeCellKey;

// ---------------------------------------------------------------------------
// Saved original IMPs for the Appearance VC.
// ---------------------------------------------------------------------------

static NSInteger (*sRowsOrig)(id, SEL, UITableView *, NSInteger);
static UITableViewCell *(*sCellOrig)(id, SEL, UITableView *, NSIndexPath *);
static CGFloat (*sHeightOrig)(id, SEL, UITableView *, NSIndexPath *);
static CGFloat (*sEstHeightOrig)(id, SEL, UITableView *, NSIndexPath *);
static void (*sSelectOrig)(id, SEL, UITableView *, NSIndexPath *);
static void (*sWillDisplayOrig)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *);
static void (*sDidEndDisplayingOrig)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *);
static BOOL (*sShouldHighlightOrig)(id, SEL, UITableView *, NSIndexPath *);
static NSIndexPath *(*sWillSelectOrig)(id, SEL, UITableView *, NSIndexPath *);
static void (*sDidHighlightOrig)(id, SEL, UITableView *, NSIndexPath *);
static void (*sDidUnhighlightOrig)(id, SEL, UITableView *, NSIndexPath *);
static BOOL (*sCanEditOrig)(id, SEL, UITableView *, NSIndexPath *);
static BOOL (*sCanMoveOrig)(id, SEL, UITableView *, NSIndexPath *);
static NSInteger (*sEditingStyleOrig)(id, SEL, UITableView *, NSIndexPath *);
static NSInteger (*sIndentOrig)(id, SEL, UITableView *, NSIndexPath *);
static UISwipeActionsConfiguration *(*sLeadingSwipeOrig)(id, SEL, UITableView *, NSIndexPath *);
static UISwipeActionsConfiguration *(*sTrailingSwipeOrig)(id, SEL, UITableView *, NSIndexPath *);
static CGFloat (*sHeightForHeaderOrig)(id, SEL, UITableView *, NSInteger);
static void (*sWillDisplayHeaderOrig)(id, SEL, UITableView *, UIView *, NSInteger);

// The moved list-icons toggle is the sole row in this native section. Keep
// native section identities intact so Eureka's other index paths do not shift.
static NSString *(*sAppearanceHeaderTitleOrig)(id, SEL, UITableView *, NSInteger);
static NSString *(*sAppearanceFooterTitleOrig)(id, SEL, UITableView *, NSInteger);
static CGFloat (*sAppearanceHeaderHeightOrig)(id, SEL, UITableView *, NSInteger);
static CGFloat (*sAppearanceFooterHeightOrig)(id, SEL, UITableView *, NSInteger);
static CGFloat (*sAppearanceHeaderEstimateOrig)(id, SEL, UITableView *, NSInteger);
static CGFloat (*sAppearanceFooterEstimateOrig)(id, SEL, UITableView *, NSInteger);

static BOOL IsMovedListIconsSection(id vc, UITableView *table, NSInteger section) {
    NSString *title = sAppearanceHeaderTitleOrig
        ? sAppearanceHeaderTitleOrig(vc, @selector(tableView:titleForHeaderInSection:), table, section) : nil;
    return [title isKindOfClass:NSString.class] &&
        [title caseInsensitiveCompare:@"Subreddits List"] == NSOrderedSame &&
        sRowsOrig && sRowsOrig(vc, @selector(tableView:numberOfRowsInSection:), table, section) == 1;
}

static NSString *AppearanceHeaderTitle(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return nil;
    return sAppearanceHeaderTitleOrig ? sAppearanceHeaderTitleOrig(vc, cmd, table, section) : nil;
}
static NSString *AppearanceFooterTitle(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return nil;
    return sAppearanceFooterTitleOrig ? sAppearanceFooterTitleOrig(vc, cmd, table, section) : nil;
}
static CGFloat AppearanceHeaderHeight(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return CGFLOAT_MIN;
    return sAppearanceHeaderHeightOrig ? sAppearanceHeaderHeightOrig(vc, cmd, table, section) : UITableViewAutomaticDimension;
}
static CGFloat AppearanceFooterHeight(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return CGFLOAT_MIN;
    return sAppearanceFooterHeightOrig ? sAppearanceFooterHeightOrig(vc, cmd, table, section) : UITableViewAutomaticDimension;
}
static CGFloat AppearanceHeaderEstimate(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return CGFLOAT_MIN;
    return sAppearanceHeaderEstimateOrig ? sAppearanceHeaderEstimateOrig(vc, cmd, table, section) : UITableViewAutomaticDimension;
}
static CGFloat AppearanceFooterEstimate(id vc, SEL cmd, UITableView *table, NSInteger section) {
    if (IsMovedListIconsSection(vc, table, section)) return CGFLOAT_MIN;
    return sAppearanceFooterEstimateOrig ? sAppearanceFooterEstimateOrig(vc, cmd, table, section) : UITableViewAutomaticDimension;
}
static inline BOOL IsThemesRow(NSIndexPath *ip) { return ip.section == 0 && ip.row == 0; }

// ---------------------------------------------------------------------------
// Appended switch rows: tweak-owned toggles appended at the END of a native
// Appearance section, next to their family (settings IA restructure: Color
// Flairs used to live in the Reborn hub, but Post Flair / User Flair are right
// here; Bold Post Titles sits with the other post-rendering toggles). This
// module already owns the Appearance table's whole replaced-method surface, so
// the appended slot is intercepted in every handler below BEFORE Eureka can
// index its form model with an out-of-bounds row (the same reason the General
// screen has exactly one remapper). Appending at a section's end shifts no
// native paths, so the Themes-row repoint above is unaffected.
// ---------------------------------------------------------------------------

// Toggle target + spec in one plain object rather than a %new method — the
// rows are tweak-owned and the Appearance VC class stays untouched beyond the
// IMP layer.
@interface ApolloAppearanceAppendedSwitchRow : NSObject
@property (nonatomic, copy) NSString *sectionTitle;   // native header title to append under
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) BOOL (^isOn)(void);
@property (nonatomic, copy) void (^setOn)(BOOL on);
- (void)switchToggled:(UISwitch *)sender;
@end

@implementation ApolloAppearanceAppendedSwitchRow
- (void)switchToggled:(UISwitch *)sender {
    if (self.setOn) self.setOn(sender.isOn);
    ApolloLog(@"ThemeManager: %@ toggle -> %d", self.title, sender.isOn);
}
@end

static NSArray<ApolloAppearanceAppendedSwitchRow *> *AppendedSwitchRows(void) {
    static NSArray<ApolloAppearanceAppendedSwitchRow *> *rows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ApolloAppearanceAppendedSwitchRow *colorFlairs = [ApolloAppearanceAppendedSwitchRow new];
        colorFlairs.sectionTitle = @"Flair";
        colorFlairs.title = @"Color Flairs";
        colorFlairs.isOn = ^BOOL { return [[NSUserDefaults standardUserDefaults] boolForKey:UDKeyEnableFlairColors]; };
        colorFlairs.setOn = ^(BOOL on) {
            sEnableFlairColors = on;
            [[NSUserDefaults standardUserDefaults] setBool:on forKey:UDKeyEnableFlairColors];
            [[NSNotificationCenter defaultCenter] postNotificationName:ApolloFlairColorsChangedNotification object:nil];
        };

        ApolloAppearanceAppendedSwitchRow *boldPostTitles = [ApolloAppearanceAppendedSwitchRow new];
        boldPostTitles.sectionTitle = @"Posts";
        boldPostTitles.title = @"Bold Post Titles";
        boldPostTitles.isOn = ^BOOL { return sBoldPostTitles; };
        boldPostTitles.setOn = ^(BOOL on) { ApolloBoldPostTitlesSetEnabled(on); };

        rows = @[ colorFlairs, boldPostTitles ];
    });
    return rows;
}

// A section's native header title via the VC's REAL titleForHeader (not
// replaced on this screen), trimmed; nil when absent.
static NSString *NativeSectionTitle(id vc, UITableView *tv, NSInteger section) {
    if (![vc respondsToSelector:@selector(tableView:titleForHeaderInSection:)]) return nil;
    NSString *title = ((NSString *(*)(id, SEL, UITableView *, NSInteger))objc_msgSend)(
        vc, @selector(tableView:titleForHeaderInSection:), tv, section);
    return [title isKindOfClass:[NSString class]]
        ? [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : nil;
}

// The row appended to `section`, if any. Sections are classified by header
// title because the Appearance form inserts/removes sections around them
// (e.g. the text-size slider), so indices aren't stable. The match is exact
// (case-insensitive): "Posts" must not catch "Large Posts" / "Compact Posts".
// A section that isn't there (future binary) simply gets nothing appended.
static ApolloAppearanceAppendedSwitchRow *AppendedRowForSection(id vc, UITableView *tv, NSInteger section) {
    NSString *title = NativeSectionTitle(vc, tv, section);
    if (title.length == 0) return nil;
    for (ApolloAppearanceAppendedSwitchRow *row in AppendedSwitchRows()) {
        if ([title caseInsensitiveCompare:row.sectionTitle] == NSOrderedSame) return row;
    }
    return nil;
}

// The appended row occupying `ip`: the first row past its section's native
// count. nil for every native row.
static ApolloAppearanceAppendedSwitchRow *AppendedRowAt(id vc, UITableView *tv, NSIndexPath *ip) {
    if (!sRowsOrig) return nil;
    ApolloAppearanceAppendedSwitchRow *row = AppendedRowForSection(vc, tv, ip.section);
    if (!row) return nil;
    NSInteger native = sRowsOrig(vc, @selector(tableView:numberOfRowsInSection:), tv, ip.section);
    return ip.row == native ? row : nil;
}

static BOOL IsSettingsIconThemeSection(id vc, UITableView *table, NSInteger section) {
    NSString *title = NativeSectionTitle(vc, table, section);
    return title.length > 0 && [title caseInsensitiveCompare:@"Other"] == NSOrderedSame;
}

static BOOL IsSettingsIconThemeRow(id vc, UITableView *table, NSIndexPath *ip) {
    return sRowsOrig && IsSettingsIconThemeSection(vc, table, ip.section) &&
        ip.row == sRowsOrig(vc, @selector(tableView:numberOfRowsInSection:), table, ip.section);
}

static BOOL IsInjectedAppearanceRow(id vc, UITableView *table, NSIndexPath *ip) {
    return IsSettingsIconThemeRow(vc, table, ip) || AppendedRowAt(vc, table, ip) != nil;
}

static NSString *SettingsIconAppearanceTitle(void) {
    switch (sSettingsIconAppearance) {
        case ApolloSettingsIconAppearanceLight: return @"Light";
        case ApolloSettingsIconAppearanceDark: return @"Dark";
        default: return @"System";
    }
}

@interface ApolloSettingsIconThemeCell : UITableViewCell
@property (nonatomic, strong) UIButton *themeMenuButton;
@property (nonatomic, strong) NSLayoutConstraint *minimumHeightConstraint;
- (void)refreshThemeMenu;
@end

@implementation ApolloSettingsIconThemeCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseIdentifier];
    if (self) {
        self.textLabel.text = @"Settings Icon Theme";
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.themeMenuButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.themeMenuButton.translatesAutoresizingMaskIntoConstraints = NO;
        self.themeMenuButton.showsMenuAsPrimaryAction = YES;
        self.themeMenuButton.accessibilityLabel = self.textLabel.text;
        [self.contentView addSubview:self.themeMenuButton];
        self.minimumHeightConstraint = [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:0];
        self.minimumHeightConstraint.priority = UILayoutPriorityRequired - 1;
        [NSLayoutConstraint activateConstraints:@[
            self.minimumHeightConstraint,
            [self.themeMenuButton.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
            [self.themeMenuButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
            [self.themeMenuButton.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
            [self.themeMenuButton.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor]
        ]];
        self.isAccessibilityElement = NO;
        self.accessibilityElements = @[self.themeMenuButton];
    }
    return self;
}

- (void)refreshThemeMenu {
    NSString *title = SettingsIconAppearanceTitle();
    self.detailTextLabel.text = title;
    self.accessibilityValue = title;
    self.themeMenuButton.accessibilityValue = title;
    NSArray<NSString *> *titles = @[@"Light", @"Dark", @"System"];
    NSArray<NSNumber *> *appearances = @[@(ApolloSettingsIconAppearanceLight),
                                        @(ApolloSettingsIconAppearanceDark),
                                        @(ApolloSettingsIconAppearanceSystem)];
    NSMutableArray<UIAction *> *actions = [NSMutableArray arrayWithCapacity:titles.count];
    __weak ApolloSettingsIconThemeCell *weakSelf = self;
    for (NSUInteger index = 0; index < titles.count; index++) {
        NSInteger appearance = appearances[index].integerValue;
        UIAction *action = [UIAction actionWithTitle:titles[index] image:nil identifier:nil handler:^(__kindof UIAction *action) {
            ApolloSetSettingsIconAppearance(appearance);
            [weakSelf refreshThemeMenu];
        }];
        action.state = sSettingsIconAppearance == appearance ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    self.themeMenuButton.menu = [UIMenu menuWithTitle:@"" children:actions];
}
@end

static UITableViewCell *BuildSettingsIconThemeCell(id vc, UITableView *table, NSIndexPath *ip) {
    ApolloSettingsIconThemeCell *cell = objc_getAssociatedObject(vc, kSettingsIconThemeCellKey);
    if (!cell) {
        cell = [[ApolloSettingsIconThemeCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        objc_setAssociatedObject(vc, kSettingsIconThemeCellKey, cell, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, kInjectedAppearanceCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Borrow a native value row's typography and colors without modifying its cell.
    UITableViewCell *donor = nil;
    for (NSInteger row = 0; sCellOrig && row < ip.row; row++) {
        UITableViewCell *candidate = sCellOrig(vc, @selector(tableView:cellForRowAtIndexPath:), table,
                                               [NSIndexPath indexPathForRow:row inSection:ip.section]);
        if (!donor) donor = candidate;
        if (candidate.detailTextLabel.text.length > 0) { donor = candidate; break; }
    }
    if (donor) {
        cell.backgroundColor = donor.backgroundColor;
        cell.textLabel.font = donor.textLabel.font;
        cell.textLabel.textColor = donor.textLabel.textColor;
        cell.detailTextLabel.font = donor.detailTextLabel.font ?: donor.textLabel.font;
        cell.detailTextLabel.textColor = donor.detailTextLabel.textColor ?: UIColor.secondaryLabelColor;
        // AutomaticDimension alone does not carry over Eureka's row minimum.
        CGSize fitting = [donor sizeThatFits:CGSizeMake(CGRectGetWidth(table.bounds), CGFLOAT_MAX)];
        cell.minimumHeightConstraint.constant = fitting.height;
    }
    [cell refreshThemeMenu];
    return cell;
}

// The first UISwitch in a cell's tree: Apollo's switch rows keep the control
// as the accessory view or as a content subview depending on the cell class.
static UISwitch *FirstSwitchInView(UIView *view) {
    if ([view isKindOfClass:[UISwitch class]]) return (UISwitch *)view;
    for (UIView *subview in view.subviews) {
        UISwitch *found = FirstSwitchInView(subview);
        if (found) return found;
    }
    return nil;
}

// Built once per (screen instance, row), re-themed from its donors and
// re-read from the row's isOn on every dequeue. The section's first native
// row donates the cell chrome (background, label font/colour); its first
// native SWITCH row donates the on-tint — copied verbatim, nil included,
// because Apollo's own switches are un-tinted (nil = the system green) and
// the appended one must match its siblings. Only a section with no switch at
// all (none today) falls back to the theme accent. (The Posts section opens
// with the Post Size value row, so row 0 alone can't be the tint donor.)
static UITableViewCell *BuildAppendedSwitchCell(id vc, UITableView *tv, NSIndexPath *ip,
                                                ApolloAppearanceAppendedSwitchRow *row) {
    const void *cellKey = (__bridge const void *)row;   // the spec's identity keys its cached cell
    UITableViewCell *cell = objc_getAssociatedObject(vc, cellKey);
    UISwitch *sw = (UISwitch *)cell.accessoryView;
    if (!cell || ![sw isKindOfClass:[UISwitch class]]) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = row.title;
        sw = [[UISwitch alloc] init];
        [sw addTarget:row action:@selector(switchToggled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        objc_setAssociatedObject(cell, kInjectedAppearanceCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(vc, cellKey, cell, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UITableViewCell *donor = nil;
    UISwitch *donorSwitch = nil;
    for (NSInteger native = 0; sCellOrig && native < ip.row; native++) {
        UITableViewCell *candidate = sCellOrig(vc, @selector(tableView:cellForRowAtIndexPath:),
                                               tv, [NSIndexPath indexPathForRow:native inSection:ip.section]);
        if (!candidate) continue;
        if (!donor) donor = candidate;
        donorSwitch = [candidate.accessoryView isKindOfClass:[UISwitch class]]
            ? (UISwitch *)candidate.accessoryView : FirstSwitchInView(candidate);
        if (donorSwitch) break;
    }
    if (donor) {
        cell.backgroundColor = donor.backgroundColor;
        cell.textLabel.font = donor.textLabel.font;
        cell.textLabel.textColor = donor.textLabel.textColor;
    }
    sw.onTintColor = donorSwitch ? donorSwitch.onTintColor : ApolloThemeAccentColor();
    sw.on = row.isOn ? row.isOn() : NO;
    return cell;
}

// ---------------------------------------------------------------------------
// Native theme screen modes.
//
// Apollo's SettingsThemeViewController is one screen holding the theme list
// AND the appearance options (Comments Theme, Use System Light/Dark Mode,
// Pure/PURER Black, plus the conditional automatic-dark-mode UI: sunset via
// CLLocation, brightness threshold, schedule pickers). The hub shows two
// views of it: "Apollo Themes" (the theme list) and "Comments Theme" (its
// section). A hidden Options copy backs the hub's App Appearance, Quick Switch
// and Dark Mode rows.
// Hidden sections keep their NATIVE indices (they just report 0 rows, nil
// header/footer, ~0 heights) so Apollo's own insert/delete/reloadSections
// bookkeeping stays consistent in every mode.
// ---------------------------------------------------------------------------

typedef NS_ENUM(NSInteger, ApolloNativeThemeScreenMode) {
    ApolloNativeThemeScreenFull = 0,   // untouched native screen (non-hub entry)
    ApolloNativeThemeScreenPicker,     // theme list only (section 0)
    ApolloNativeThemeScreenOptions,    // staged only: the Pure Black rows
    ApolloNativeThemeScreenComments,   // comments theme section only
};

static const void *kNativeScreenModeKey = &kNativeScreenModeKey;
static ApolloNativeThemeScreenMode sPendingNativeScreenMode = ApolloNativeThemeScreenFull;

static ApolloNativeThemeScreenMode NativeScreenModeFor(id vc) {
    NSNumber *n = objc_getAssociatedObject(vc, kNativeScreenModeKey);
    return n ? (ApolloNativeThemeScreenMode)n.integerValue : ApolloNativeThemeScreenFull;
}

// Section classification is by header title because the options sections are
// conditional (toggling "Use System" inserts/removes sections), so indices
// aren't stable — but "Comments Theme" vs the rest is. The flag lets our own
// titleForHeaderInSection hook pass the raw title through when we're the caller.
static BOOL sRawHeaderTitleQuery = NO;

static NSString *NativeScreenRawHeaderTitle(id vc, UITableView *tv, long long section) {
    sRawHeaderTitleQuery = YES;
    id title = ((id (*)(id, SEL, id, long long))objc_msgSend)(
        vc, @selector(tableView:titleForHeaderInSection:), tv, section);
    sRawHeaderTitleQuery = NO;
    return [title isKindOfClass:NSString.class] ? title : nil;
}

static NSString * const kUseSystemLightDarkModeKey = @"UseSystemLightDarkMode";

static NSUserDefaults *NativeThemeGroupDefaults(void) {
    static NSUserDefaults *suite;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ suite = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.christianselig.apollo"]; });
    return suite;
}

static BOOL TitleIs(NSString *title, NSString *wanted) {
    return title && [title caseInsensitiveCompare:wanted] == NSOrderedSame;
}

// The Pure Black rows are always Apollo's last section. Their header isn't a
// reliable marker: "Light/Dark Mode" or "Dark Mode" depending on Use System,
// and "Switch Mode" with Use System on while switching is automatic.
static BOOL IsPureBlackSection(id vc, UITableView *tv, long long section) {
    long long count = ((long long (*)(id, SEL, id))objc_msgSend)(vc, @selector(numberOfSectionsInTableView:), tv);
    return section > 0 && section == count - 1;
}

// The staged Options screen keeps only the Pure Black rows visible, so
// Apollo's row updates there stay consistent. Theme Manager's App Appearance
// card replaces the System row, the Light/Dark list and Switch Mode (iOS does
// the automatic switching).
static BOOL NativeScreenSectionVisibleWithTitle(id vc, UITableView *tv, long long section, NSString *title) {
    switch (NativeScreenModeFor(vc)) {
        case ApolloNativeThemeScreenFull:
            return YES;
        case ApolloNativeThemeScreenPicker:
            return section == 0;
        case ApolloNativeThemeScreenOptions:
            return section != 0 && IsPureBlackSection(vc, tv, section);
        case ApolloNativeThemeScreenComments: {
            // A titleless section is not a comments section (rangeOfString: on
            // nil would report location 0, not NSNotFound).
            BOOL isComments = title.length &&
                [title rangeOfString:@"comment" options:NSCaseInsensitiveSearch].location != NSNotFound;
            return section != 0 && isComments;
        }
    }
    return YES;
}

static BOOL NativeScreenSectionVisible(id vc, UITableView *tv, long long section) {
    if (NativeScreenModeFor(vc) == ApolloNativeThemeScreenFull) return YES; // skip the title query
    return NativeScreenSectionVisibleWithTitle(vc, tv, section, NativeScreenRawHeaderTitle(vc, tv, section));
}

// With the table's sectionHeaderHeight left automatic, UIKit gives an empty,
// untitled section an ~18pt header without asking the delegate, so every
// hidden section would leave a gap.
static void CollapseHiddenNativeSections(id vc) {
    if (NativeScreenModeFor(vc) == ApolloNativeThemeScreenFull) return;
    UITableView *tv = ApolloObjectIvar(vc, "tableView");
    if ([tv isKindOfClass:UITableView.class]) tv.sectionHeaderHeight = 0.0;
}

// A loaded SettingsThemeViewController in `mode`, made by Apollo's own screen
// factory without putting Appearance in any visible back stack. Its selection
// handler initializes Swift-only state.
static UIViewController *StageNativeThemeScreen(ApolloNativeThemeScreenMode mode) {
    Class appearanceClass = objc_getClass("_TtC6Apollo32SettingsAppearanceViewController");
    if (!sSelectOrig || !appearanceClass) return nil;
    UIViewController *appearance = [(UIViewController *)[appearanceClass alloc] initWithNibName:nil bundle:nil];
    if (!appearance) return nil;
    UINavigationController *staging = [[UINavigationController alloc] initWithRootViewController:appearance];
    [appearance loadViewIfNeeded];
    UITableView *table = [appearance respondsToSelector:@selector(tableView)]
        ? ((UITableView *(*)(id, SEL))objc_msgSend)(appearance, @selector(tableView)) : nil;
    if (!table) return nil;
    sPendingNativeScreenMode = mode;
    [UIView performWithoutAnimation:^{
        sSelectOrig(appearance, @selector(tableView:didSelectRowAtIndexPath:), table,
            [NSIndexPath indexPathForRow:0 inSection:0]);
    }];
    UIViewController *native = staging.topViewController;
    sPendingNativeScreenMode = ApolloNativeThemeScreenFull;
    if (native == appearance || ![native isMemberOfClass:objc_getClass("_TtC6Apollo27SettingsThemeViewController")]) return nil;
    [staging setViewControllers:@[appearance] animated:NO];
    objc_setAssociatedObject(native, kNativeScreenModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [native loadViewIfNeeded];
    CollapseHiddenNativeSections(native);
    return native;
}

static BOOL OpenNativeThemeScreenFromHub(UIViewController *hub,
                                         ApolloNativeThemeScreenMode mode,
                                         NSString *title) {
    if (!sSelectOrig || !hub.navigationController) return NO;
    Class appearanceClass = objc_getClass("_TtC6Apollo32SettingsAppearanceViewController");
    if (!appearanceClass) return NO;
    for (UIViewController *vc in hub.navigationController.viewControllers.reverseObjectEnumerator) {
        if (![vc isMemberOfClass:appearanceClass]) continue;
        UITableView *tableView = nil;
        if ([vc respondsToSelector:@selector(tableView)]) {
            tableView = ((UITableView *(*)(id, SEL))objc_msgSend)(vc, @selector(tableView));
        }
        if (!tableView) return NO;
        // Consumed by the pushed VC's viewDidLoad, so the table is filtered
        // from its very first layout (no flash of the full screen mid-push).
        sPendingNativeScreenMode = mode;
        NSIndexPath *themes = [NSIndexPath indexPathForRow:0 inSection:0];
        sSelectOrig(vc, @selector(tableView:didSelectRowAtIndexPath:), tableView, themes);
        dispatch_async(dispatch_get_main_queue(), ^{
            sPendingNativeScreenMode = ApolloNativeThemeScreenFull; // if the push never made a VC
            UIViewController *top = hub.navigationController.topViewController;
            if (!top || top == hub) return;
            top.title = title;
            // Repair path: if viewDidLoad somehow ran without consuming the
            // pending mode, stamp it now and refilter.
            if (NativeScreenModeFor(top) != mode &&
                [top isMemberOfClass:objc_getClass("_TtC6Apollo27SettingsThemeViewController")]) {
                objc_setAssociatedObject(top, kNativeScreenModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                CollapseHiddenNativeSections(top);
                // A stored Swift property with no ObjC getter.
                UITableView *tv = ApolloObjectIvar(top, "tableView");
                if ([tv isKindOfClass:UITableView.class]) [tv reloadData];
            }
        });
        return YES;
    }
    UIViewController *native = StageNativeThemeScreen(mode);
    if (!native) return NO;
    native.title = title;
    [hub.navigationController pushViewController:native animated:YES];
    return YES;
}

extern "C" BOOL ApolloThemeOpenNativeCommentsThemeFromHub(UIViewController *hub) {
    return OpenNativeThemeScreenFromHub(hub, ApolloNativeThemeScreenComments, @"Comments Theme");
}

// ---------------------------------------------------------------------------
// Stock themes for Browse Themes: read from a staged Apollo Themes screen and
// picked through it, so Apollo's own selection handler saves the theme.
// Row 0 of its section 0 is the injected Custom row.
// ---------------------------------------------------------------------------

static void EachStockPickerRow(BOOL (^body)(UIViewController *native, UITableView *tv,
                                            NSIndexPath *ip, UITableViewCell *cell)) {
    UIViewController *native = StageNativeThemeScreen(ApolloNativeThemeScreenPicker);
    UITableView *tv = native ? ApolloObjectIvar(native, "tableView") : nil;
    if (![tv isKindOfClass:UITableView.class]) {
        ApolloLog(@"ThemeUI: no staged Apollo Themes screen");
        return;
    }
    long long rows = ((long long (*)(id, SEL, id, long long))objc_msgSend)(
        native, @selector(tableView:numberOfRowsInSection:), tv, 0);
    for (long long row = 1; row < rows; row++) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:0];
        UITableViewCell *cell = ((UITableViewCell *(*)(id, SEL, id, id))objc_msgSend)(
            native, @selector(tableView:cellForRowAtIndexPath:), tv, ip);
        if (!cell.textLabel.text.length) continue;
        if (!body(native, tv, ip, cell)) return;
    }
}

extern "C" NSArray<NSDictionary *> *ApolloThemeStockThemeList(void) {
    NSMutableArray<NSDictionary *> *themes = [NSMutableArray array];
    EachStockPickerRow(^BOOL(UIViewController *native, UITableView *tv, NSIndexPath *ip, UITableViewCell *cell) {
        // Apollo checks its row outside cellForRow, so ask the runtime.
        BOOL selected = ApolloThemeIsActiveStockTheme(cell.textLabel.text);
        [themes addObject:@{@"name": cell.textLabel.text, @"selected": @(selected)}];
        return YES;
    });
    ApolloLog(@"ThemeUI: %lu stock themes from Apollo's picker", (unsigned long)themes.count);
    return themes;
}

extern "C" BOOL ApolloThemeSelectStockTheme(NSString *name) {
    __block BOOL found = NO;
    EachStockPickerRow(^BOOL(UIViewController *native, UITableView *tv, NSIndexPath *ip, UITableViewCell *cell) {
        if (![cell.textLabel.text isEqualToString:name]) return YES;
        found = YES;
        ((void (*)(id, SEL, id, id))objc_msgSend)(native, @selector(tableView:didSelectRowAtIndexPath:), tv, ip);
        return NO;
    });
    ApolloLog(@"ThemeUI: stock theme %@ %@", name, found ? @"selected" : @"not found");
    return found;
}

// ---------------------------------------------------------------------------
// Comments Theme menu: Theme Manager's Comments Theme row lists Apollo's
// comments themes in a menu, each with its depth colors. The list and the
// pick both go through a staged Comments Theme screen, so choosing a theme
// runs Apollo's own selection handler.
// ---------------------------------------------------------------------------

static UIImage *CommentDepthDotsImage(NSArray<UIColor *> *colors, CGFloat d, CGFloat step) {
    const CGFloat lineWidth = 0.75, margin = 0.5;
    CGSize size = CGSizeMake(d + step * (colors.count - 1) + 2.0 * margin, d + 2.0 * margin);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            for (NSUInteger i = 0; i < colors.count; i++) {
                UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(margin + step * i, margin, d, d)];
                [colors[i] setFill];
                [dot fill];
                // Keeps dark depth colors visible on a dark menu.
                [[UIColor.separatorColor colorWithAlphaComponent:0.6] setStroke];
                dot.lineWidth = lineWidth;
                [dot stroke];
            }
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// Without attributed titles the dots go in the image slot, which iOS 26
// fits into 36pt (centered 55pt in, title at 79pt). Alignment insets let the
// strip hang 1pt toward the checkmark and 3pt into the gap before the title.
static UIImage *CommentDepthDotsSlotImage(NSArray<UIColor *> *colors) {
    const CGFloat d = 7.5, step = colors.count > 1 ? (39.0 - d) / (colors.count - 1) : 0.0;
    return [CommentDepthDotsImage(colors, d, step) imageWithAlignmentRectInsets:UIEdgeInsetsMake(0, 1.0, 0, 3.0)];
}

// The name, then the dots in a column after the longest name, like the
// Comments Theme page. iPhone menus are 250pt wide and give the title about
// 178pt, so the dots shrink from the page's 10pt to fit on the name's line.
static const CGFloat kCommentsThemeTitleWidth = 174.0;

static NSAttributedString *CommentsThemeTitle(NSString *name, NSArray<UIColor *> *colors, CGFloat column) {
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:name];
    if (!colors.count) return title;
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    CGFloat width = MIN(106.0, MAX(kCommentsThemeTitleWidth - column, 48.0));
    CGFloat d = MIN(10.0, MAX(6.0, width * 0.11));
    CGFloat step = colors.count > 1 ? (width - d) / (colors.count - 1) : 0.0;
    NSTextAttachment *dots = [NSTextAttachment new];
    dots.image = CommentDepthDotsImage(colors, d, step);
    CGSize size = dots.image.size;
    dots.bounds = CGRectMake(0, round((font.capHeight - size.height) / 2.0), size.width, size.height);
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:column options:@{}]];
    [title appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t"]];
    [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:dots]];
    [title addAttribute:NSParagraphStyleAttributeName value:para range:NSMakeRange(0, title.length)];
    return title;
}

// If the staged screen can't be read, the menu offers the page instead.
static NSArray<UIMenuElement *> *CommentsThemePageFallback(UIViewController *host) {
    __weak UIViewController *weakHost = host;
    return @[[UIAction actionWithTitle:@"Open Comments Theme" image:nil identifier:nil
                               handler:^(__kindof UIAction *a) {
        UIViewController *strongHost = weakHost;
        if (strongHost) ApolloThemeOpenNativeCommentsThemeFromHub(strongHost);
    }]];
}

// One action per comments theme row of a staged Comments Theme screen.
// Apollo's CommentColorThemeTableViewCell lays out a name label, the depth
// dots (plain 10pt UIViews, in order) and a checkmark image view. The cell's
// own textLabel, empty, can sit among them once anything has touched it.
static NSArray<UIMenuElement *> *CommentsThemeMenuElements(UIViewController *host, void (^didPick)(void)) {
    UIViewController *native = StageNativeThemeScreen(ApolloNativeThemeScreenComments);
    UITableView *tv = native ? ApolloObjectIvar(native, "tableView") : nil;
    if (![tv isKindOfClass:UITableView.class]) {
        ApolloLog(@"ThemeUI: comments theme menu has no staged screen");
        return CommentsThemePageFallback(host);
    }
    native.overrideUserInterfaceStyle = host.traitCollection.userInterfaceStyle;

    // Read every row first: the dots column sits past the longest name.
    NSMutableArray<NSArray<NSDictionary *> *> *sectionRows = [NSMutableArray array];
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    CGFloat longestName = 0.0;
    long long sections = ((long long (*)(id, SEL, id))objc_msgSend)(native, @selector(numberOfSectionsInTableView:), tv);
    for (long long section = 0; section < sections; section++) {
        if (!NativeScreenSectionVisible(native, tv, section)) continue;
        long long rows = ((long long (*)(id, SEL, id, long long))objc_msgSend)(
            native, @selector(tableView:numberOfRowsInSection:), tv, section);
        NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
        for (long long row = 0; row < rows; row++) {
            NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:section];
            UITableViewCell *cell = ((UITableViewCell *(*)(id, SEL, id, id))objc_msgSend)(
                native, @selector(tableView:cellForRowAtIndexPath:), tv, ip);
            UILabel *label = nil;
            UIImageView *check = nil;
            NSMutableArray<UIColor *> *dots = [NSMutableArray array];
            for (UIView *view in cell.contentView.subviews) {
                if ([view isKindOfClass:UILabel.class]) {
                    if (!label.text.length) label = (UILabel *)view;
                } else if ([view isKindOfClass:UIImageView.class]) {
                    check = (UIImageView *)view;
                } else if ([view isMemberOfClass:UIView.class] && view.backgroundColor) {
                    [dots addObject:view.backgroundColor];
                }
            }
            NSString *name = label.text;
            if (!name.length) continue;
            if (dots.count != 7) ApolloLog(@"ThemeUI: comments theme %@ has %lu dots", name, (unsigned long)dots.count);
            longestName = MAX(longestName, ceil([name sizeWithAttributes:@{NSFontAttributeName: font}].width));
            BOOL selected = check.image && !check.hidden && check.alpha > 0.01;
            [items addObject:@{@"name": name, @"dots": dots, @"ip": ip, @"selected": @(selected)}];
        }
        if (items.count) [sectionRows addObject:items];
    }
    if (!sectionRows.count) {
        ApolloLog(@"ThemeUI: comments theme menu found no themes");
        return CommentsThemePageFallback(host);
    }

    // attributedTitle is UIKit-private (iOS 27 has it); without it the dots
    // stay in the image slot ahead of the name.
    BOOL attributedTitles = [UIAction instancesRespondToSelector:@selector(setAttributedTitle:)];
    CGFloat column = longestName + 12.0;
    NSMutableArray<UIMenuElement *> *groups = [NSMutableArray array];
    for (NSArray<NSDictionary *> *items in sectionRows) {
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];
        for (NSDictionary *item in items) {
            NSIndexPath *ip = item[@"ip"];
            NSArray<UIColor *> *dots = item[@"dots"];
            UIImage *image = !attributedTitles && dots.count ? CommentDepthDotsSlotImage(dots) : nil;
            UIAction *action = [UIAction actionWithTitle:item[@"name"] image:image identifier:nil
                                                 handler:^(__kindof UIAction *a) {
                ((void (*)(id, SEL, id, id))objc_msgSend)(native, @selector(tableView:didSelectRowAtIndexPath:), tv, ip);
                if (didPick) didPick();
            }];
            if (attributedTitles) {
                ((void (*)(id, SEL, id))objc_msgSend)(action, @selector(setAttributedTitle:),
                                                      CommentsThemeTitle(item[@"name"], dots, column));
            }
            action.state = [item[@"selected"] boolValue] ? UIMenuElementStateOn : UIMenuElementStateOff;
            [actions addObject:action];
        }
        [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil
                                        options:UIMenuOptionsDisplayInline children:actions]];
    }
    return groups.count == 1 ? ((UIMenu *)groups.firstObject).children : groups;
}

extern "C" UIMenu *ApolloThemeCommentsThemeMenu(UIViewController *host, void (^didPick)(void)) {
    __weak UIViewController *weakHost = host;
    void (^provider)(void (^)(NSArray<UIMenuElement *> *)) = ^(void (^completion)(NSArray<UIMenuElement *> *)) {
        UIViewController *strongHost = weakHost;
        completion(strongHost ? CommentsThemeMenuElements(strongHost, didPick) : @[]);
    };
    UIDeferredMenuElement *element = nil;
    if (@available(iOS 15.0, *)) {
        element = [UIDeferredMenuElement elementWithUncachedProvider:provider];
    } else {
        element = [UIDeferredMenuElement elementWithProvider:provider];
    }
    return [UIMenu menuWithTitle:@"" children:@[element]];
}

static NSInteger Rows(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (IsMovedListIconsSection(self, tv, section)) return 0;
    NSInteger n = sRowsOrig ? sRowsOrig(self, _cmd, tv, section) : 0;
    if (AppendedRowForSection(self, tv, section) || IsSettingsIconThemeSection(self, tv, section)) n += 1; // the appended row slot
    return n;
}

// The Themes row is a Eureka LabelRow: its cell (Eureka.LabelCellOf<String>)
// renders through the legacy .textLabel, and Eureka re-renders it FROM THE ROW
// MODEL (textLabel.text = row.title, i.e. "Themes", then Apollo's cellUpdate
// re-applies its medium-weight font) on every Cell.update(). Our rewrite runs
// from cellForRow and willDisplay, which covers dequeues, reloads and the
// scroll-back-into-view case — but Eureka also calls row.updateCell() from
// Cell.tintColorDidChange(), and that path never touches the table view's
// delegate. UIKit dims the presenting view's tint while a UIAlertController is
// up, so presenting the Post Size action sheet reverted the label to "Themes"
// and dismissing it (another tint change → another re-render) left it there;
// only picking an option reloaded the table and healed it (#993). So the cell
// is marked and its own runtime class gets a tintColorDidChange override that
// re-asserts our label after Eureka's re-render. The class is taken from the
// live cell rather than a hardcoded mangled generic name, so it follows
// whatever Eureka hands us.
//
// The content-configuration branch stays for the case where a future Apollo
// build moves this row onto UIListContentConfiguration: there .textLabel is the
// invisible legacy label and only the configuration's text renders.
static const void *kThemesRowCellKey = &kThemesRowCellKey;

// The cell class carrying our tintColorDidChange override, and the IMP it
// displaced (Eureka.Cell's). Resolved from the first Themes cell we see.
static Class sThemesCellClass = Nil;
static void (*sThemesCellTintOrig)(id, SEL) = NULL;

static void RewriteThemesRowLabel(UITableViewCell *cell);

static void ThemesCellTintColorDidChange(UITableViewCell *self, SEL _cmd) {
    if (sThemesCellTintOrig) sThemesCellTintOrig(self, _cmd);   // Eureka: row.updateCell() → "Themes" + medium font
    if (objc_getAssociatedObject(self, kThemesRowCellKey)) RewriteThemesRowLabel(self);
}

static void InstallThemesCellTintHook(Class cls) {
    if (!cls || sThemesCellClass) return;
    // A KVO/isa-swizzled cell reports a dynamic subclass; hook the class that
    // actually owns the Eureka override chain, not the ephemeral subclass.
    while (cls && strncmp(class_getName(cls), "NSKVONotifying_", 15) == 0) cls = class_getSuperclass(cls);
    SEL sel = @selector(tintColorDidChange);
    Method m = class_getInstanceMethod(cls, sel);              // inherited Eureka.Cell override (or UIView's)
    if (!m) return;
    sThemesCellClass = cls;
    sThemesCellTintOrig = (void (*)(id, SEL))method_getImplementation(m);
    class_replaceMethod(cls, sel, (IMP)ThemesCellTintColorDidChange, "v@:");
    ApolloLog(@"ThemeManager: Themes row tint hook installed on %@", NSStringFromClass(cls));
}

static void RewriteThemesRowLabel(UITableViewCell *cell) {
    if (!objc_getAssociatedObject(cell, kThemesRowCellKey)) {
        objc_setAssociatedObject(cell, kThemesRowCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        InstallThemesCellTintHook(object_getClass(cell));
    }
    UIImage *themeIcon = ApolloSettingsIconTileImage(@"paintbrush.fill", ApolloThemeManagerIconColor(), cell.traitCollection);
    cell.imageView.image = themeIcon;
    if ([cell.contentConfiguration isKindOfClass:[UIListContentConfiguration class]]) {
        UIListContentConfiguration *config = [(UIListContentConfiguration *)cell.contentConfiguration copy];
        config.text = @"Theme Manager";
        config.image = themeIcon;
        cell.contentConfiguration = config;
    }
    cell.textLabel.text = @"Theme Manager";
    // Apollo gives its Themes row a medium-weight face; every other row on this
    // screen is regular. The row is ours now, so match its neighbours — same
    // size (tracks Apollo's own text-size slider), regular weight (#993).
    UIFont *font = cell.textLabel.font;
    if (font.pointSize > 0) cell.textLabel.font = [UIFont systemFontOfSize:font.pointSize weight:UIFontWeightRegular];
}

static UITableViewCell *Cell(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsSettingsIconThemeRow(self, tv, ip)) return BuildSettingsIconThemeCell(self, tv, ip);
    ApolloAppearanceAppendedSwitchRow *appended = AppendedRowAt(self, tv, ip);
    if (appended) return BuildAppendedSwitchCell(self, tv, ip, appended);
    UITableViewCell *cell = sCellOrig ? sCellOrig(self, _cmd, tv, ip)
                                      : [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (IsThemesRow(ip)) RewriteThemesRowLabel(cell);
    return cell;
}

// An appended slot borrows its section's first native row's height answers
// (same visual row class); everything else falls through. Every handler below
// intercepts the appended slot before calling the original — the original
// would index Eureka's form model with an out-of-bounds row.
static CGFloat Height(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) {
        if (ip.row == 0 || !sHeightOrig) return UITableViewAutomaticDimension;
        return sHeightOrig(self, _cmd, tv, [NSIndexPath indexPathForRow:0 inSection:ip.section]);
    }
    return sHeightOrig ? sHeightOrig(self, _cmd, tv, ip) : UITableViewAutomaticDimension;
}
static CGFloat EstHeight(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) {
        if (ip.row == 0 || !sEstHeightOrig) return 52.0;
        return sEstHeightOrig(self, _cmd, tv, [NSIndexPath indexPathForRow:0 inSection:ip.section]);
    }
    return sEstHeightOrig ? sEstHeightOrig(self, _cmd, tv, ip) : 52.0;
}

static void Select(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) { [tv deselectRowAtIndexPath:ip animated:YES]; return; }
    if (IsThemesRow(ip)) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        ApolloThemeManagerViewController *vc = [[ApolloThemeManagerViewController alloc] init];
        [((UIViewController *)self).navigationController pushViewController:vc animated:YES];
        return;
    }
    if (sSelectOrig) sSelectOrig(self, _cmd, tv, ip);
}

static void WillDisplay(id self, SEL _cmd, UITableView *tv, UITableViewCell *cell, NSIndexPath *ip) {
    ApolloNewSettingsDecorateCell(tv, cell, ApolloNewSettingsScreenTitle((UIViewController *)self));
    if (IsInjectedAppearanceRow(self, tv, ip)) return;
    if (sWillDisplayOrig) sWillDisplayOrig(self, _cmd, tv, cell, ip);
    if (IsThemesRow(ip)) RewriteThemesRowLabel(cell);
}

static void DidEndDisplaying(id self, SEL _cmd, UITableView *tv, UITableViewCell *cell, NSIndexPath *ip) {
    if (objc_getAssociatedObject(cell, kInjectedAppearanceCellKey) || IsInjectedAppearanceRow(self, tv, ip)) return;
    if (sDidEndDisplayingOrig) sDidEndDisplayingOrig(self, _cmd, tv, cell, ip);
}
static BOOL ShouldHighlight(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return NO;   // each injected row owns its control
    if (IsThemesRow(ip)) return YES;
    return sShouldHighlightOrig ? sShouldHighlightOrig(self, _cmd, tv, ip) : YES;
}
static NSIndexPath *WillSelect(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return nil;
    if (IsThemesRow(ip)) return ip;
    if (!sWillSelectOrig) return ip;
    NSIndexPath *r = sWillSelectOrig(self, _cmd, tv, ip);
    return r ? ip : nil;
}
static void DidHighlight(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return;
    if (sDidHighlightOrig) sDidHighlightOrig(self, _cmd, tv, ip);
}
static void DidUnhighlight(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return;
    if (sDidUnhighlightOrig) sDidUnhighlightOrig(self, _cmd, tv, ip);
}
static BOOL CanEdit(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return NO;
    if (IsThemesRow(ip)) return NO;
    return sCanEditOrig ? sCanEditOrig(self, _cmd, tv, ip) : NO;
}
static BOOL CanMove(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return NO;
    if (IsThemesRow(ip)) return NO;
    return sCanMoveOrig ? sCanMoveOrig(self, _cmd, tv, ip) : NO;
}
static NSInteger EditingStyle(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return UITableViewCellEditingStyleNone;
    if (IsThemesRow(ip)) return UITableViewCellEditingStyleNone;
    return sEditingStyleOrig ? sEditingStyleOrig(self, _cmd, tv, ip) : UITableViewCellEditingStyleNone;
}
static NSInteger Indent(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return 0;
    return sIndentOrig ? sIndentOrig(self, _cmd, tv, ip) : 0;
}
static UISwipeActionsConfiguration *LeadingSwipe(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return nil;
    if (IsThemesRow(ip)) return nil;
    return sLeadingSwipeOrig ? sLeadingSwipeOrig(self, _cmd, tv, ip) : nil;
}
static UISwipeActionsConfiguration *TrailingSwipe(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (IsInjectedAppearanceRow(self, tv, ip)) return nil;
    if (IsThemesRow(ip)) return nil;
    return sTrailingSwipeOrig ? sTrailingSwipeOrig(self, _cmd, tv, ip) : nil;
}

// ---------------------------------------------------------------------------
// Keep the first section header ("Themes") the height it first displayed at.
//
// Eureka answers heightForHeaderInSection: with UITableViewAutomaticDimension,
// so UIKit self-sizes the header view — and for the FIRST section that
// measurement includes an extra ~17pt of top padding whenever UIKit considers
// the header the table's "top header". That decision isn't stable: UIKit ties
// it to the navigation controller's scroll-view observation state
// (UIScrollView._shouldAdjustLayoutToCollapseTopSpacing — the iOS 26 name; the
// same flip reproduces on iOS 17), which is on while the bar is observing this
// table (first display → unpadded, 38pt at default size) and off after any
// UIAlertController has been presented over it. The next reload then measures
// the reused header WITH the padding (55.33pt) and the whole table jumps down
// by 17pt: change Post Size, toggle Use System Text Size. Stock Apollo does
// this too (verified against main), it just went unnoticed until the label fix
// had people watching this exact row.
//
// Rather than chase UIKit's private flag, pin the section 0 header to the
// height UIKit gave it the first time it was displayed, per screen instance and
// per content size category (the only input that legitimately changes it —
// Apollo restyles the header font in willDisplayHeaderView, AFTER UIKit has
// measured, so Apollo's own text-size slider never affected the height). The
// label sits identically inside the pinned frame whether or not UIKit later
// flags the header as "top", so nothing visible moves.
// ---------------------------------------------------------------------------
static const void *kThemesHeaderPinKey = &kThemesHeaderPinKey;   // @{@"category": NSString, @"height": NSNumber}

static CGFloat HeightForHeader(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (section == 0) {
        NSDictionary *pin = objc_getAssociatedObject(self, kThemesHeaderPinKey);
        NSString *category = tv.traitCollection.preferredContentSizeCategory ?: @"";
        if (pin && [pin[@"category"] isEqualToString:category]) return [pin[@"height"] doubleValue];
    }
    return sHeightForHeaderOrig ? sHeightForHeaderOrig(self, _cmd, tv, section) : UITableViewAutomaticDimension;
}

static void WillDisplayHeader(id self, SEL _cmd, UITableView *tv, UIView *view, NSInteger section) {
    if (sWillDisplayHeaderOrig) sWillDisplayHeaderOrig(self, _cmd, tv, view, section);
    ApolloSettingsApplySectionHeaderTypography(view);
    if (section != 0 || view.bounds.size.height <= 0) return;
    NSString *category = tv.traitCollection.preferredContentSizeCategory ?: @"";
    NSDictionary *pin = objc_getAssociatedObject(self, kThemesHeaderPinKey);
    if (!pin || ![pin[@"category"] isEqualToString:category]) {
        objc_setAssociatedObject(self, kThemesHeaderPinKey,
                                 @{@"category": category, @"height": @(view.bounds.size.height)},
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#define SAVE_AND_REPLACE(sel, var, fn, sig) do { \
    Method m = class_getInstanceMethod(cls, sel); \
    var = m ? (typeof(var))class_getMethodImplementation(cls, sel) : NULL; \
    class_replaceMethod(cls, sel, (IMP)fn, sig); \
} while (0)

static void InstallAppearanceHooks(void) {
    static BOOL installed = NO;
    if (installed) return;
    Class cls = objc_getClass("_TtC6Apollo32SettingsAppearanceViewController");
    if (!cls) { ApolloLog(@"ThemeManager: SettingsAppearanceViewController missing"); return; }

    SAVE_AND_REPLACE(@selector(tableView:heightForHeaderInSection:), sHeightForHeaderOrig, HeightForHeader, "d@:@q");
    SAVE_AND_REPLACE(@selector(tableView:willDisplayHeaderView:forSection:), sWillDisplayHeaderOrig, WillDisplayHeader, "v@:@@q");
    SAVE_AND_REPLACE(@selector(tableView:numberOfRowsInSection:), sRowsOrig, Rows, "q@:@q");
    SAVE_AND_REPLACE(@selector(tableView:titleForHeaderInSection:), sAppearanceHeaderTitleOrig, AppearanceHeaderTitle, "@@:@q");
    SAVE_AND_REPLACE(@selector(tableView:titleForFooterInSection:), sAppearanceFooterTitleOrig, AppearanceFooterTitle, "@@:@q");
    SAVE_AND_REPLACE(@selector(tableView:heightForHeaderInSection:), sAppearanceHeaderHeightOrig, AppearanceHeaderHeight, "d@:@q");
    SAVE_AND_REPLACE(@selector(tableView:heightForFooterInSection:), sAppearanceFooterHeightOrig, AppearanceFooterHeight, "d@:@q");
    SAVE_AND_REPLACE(@selector(tableView:estimatedHeightForHeaderInSection:), sAppearanceHeaderEstimateOrig, AppearanceHeaderEstimate, "d@:@q");
    SAVE_AND_REPLACE(@selector(tableView:estimatedHeightForFooterInSection:), sAppearanceFooterEstimateOrig, AppearanceFooterEstimate, "d@:@q");
    SAVE_AND_REPLACE(@selector(tableView:cellForRowAtIndexPath:), sCellOrig, Cell, "@@:@@");
    SAVE_AND_REPLACE(@selector(tableView:heightForRowAtIndexPath:), sHeightOrig, Height, "d@:@@");
    SAVE_AND_REPLACE(@selector(tableView:estimatedHeightForRowAtIndexPath:), sEstHeightOrig, EstHeight, "d@:@@");
    SAVE_AND_REPLACE(@selector(tableView:didSelectRowAtIndexPath:), sSelectOrig, Select, "v@:@@");
    SAVE_AND_REPLACE(@selector(tableView:willDisplayCell:forRowAtIndexPath:), sWillDisplayOrig, WillDisplay, "v@:@@@");
    SAVE_AND_REPLACE(@selector(tableView:didEndDisplayingCell:forRowAtIndexPath:), sDidEndDisplayingOrig, DidEndDisplaying, "v@:@@@");
    SAVE_AND_REPLACE(@selector(tableView:shouldHighlightRowAtIndexPath:), sShouldHighlightOrig, ShouldHighlight, "B@:@@");
    SAVE_AND_REPLACE(@selector(tableView:willSelectRowAtIndexPath:), sWillSelectOrig, WillSelect, "@@:@@");
    SAVE_AND_REPLACE(@selector(tableView:didHighlightRowAtIndexPath:), sDidHighlightOrig, DidHighlight, "v@:@@");
    SAVE_AND_REPLACE(@selector(tableView:didUnhighlightRowAtIndexPath:), sDidUnhighlightOrig, DidUnhighlight, "v@:@@");
    SAVE_AND_REPLACE(@selector(tableView:canEditRowAtIndexPath:), sCanEditOrig, CanEdit, "B@:@@");
    SAVE_AND_REPLACE(@selector(tableView:canMoveRowAtIndexPath:), sCanMoveOrig, CanMove, "B@:@@");
    SAVE_AND_REPLACE(@selector(tableView:editingStyleForRowAtIndexPath:), sEditingStyleOrig, EditingStyle, "q@:@@");
    SAVE_AND_REPLACE(@selector(tableView:indentationLevelForRowAtIndexPath:), sIndentOrig, Indent, "q@:@@");
    SAVE_AND_REPLACE(@selector(tableView:leadingSwipeActionsConfigurationForRowAtIndexPath:), sLeadingSwipeOrig, LeadingSwipe, "@@:@@");
    SAVE_AND_REPLACE(@selector(tableView:trailingSwipeActionsConfigurationForRowAtIndexPath:), sTrailingSwipeOrig, TrailingSwipe, "@@:@@");

    installed = YES;
    ApolloLog(@"ThemeManager: Appearance row hook installed");
}

// ---------------------------------------------------------------------------
// Keep the enabled flag truthful when the user picks a stock theme.
// ---------------------------------------------------------------------------

// Set while Apollo's picker saves the stock theme the user tapped.
static BOOL sStockThemePickInProgress = NO;

%hook NSUserDefaults
- (void)setObject:(id)value forKey:(NSString *)key {
    %orig;
    if ([key isEqualToString:kAppColorThemeKey] && [value isKindOfClass:[NSString class]]) {
        ApolloThemeStore *store = [ApolloThemeStore shared];
        NSString *donor = [store runtimeDonorTheme];
        if (sStockThemePickInProgress) {
            // Kept even when it's the donor (Outrun): the stored key alone
            // can't tell that pick from a custom theme borrowing the slot, so
            // Theme Manager showed, and Disable restored, the theme before it.
            store.previousApolloTheme = value;
        } else if (![(NSString *)value isEqualToString:donor] && store.customThemeEnabled) {
            ApolloLog(@"ThemeManager: user picked %@ — disabling custom theme", value);
            [store selectApolloTheme];
            store.previousApolloTheme = nil; // user explicitly chose this; drop stale memory
            ApolloThemeRuntimeReload();
            ApolloThemeRuntimeInvalidate();
        }
    }
}
%end

// ---------------------------------------------------------------------------
// Theme picker: show "Custom", not the donor (donor-identity de-leak, §13.1/§21).
//
// While a custom theme is active Apollo's own picker would mark Outrun (the
// runtime donor) as selected. Inject a "Custom" row at the top of the APP THEME
// list (section 0) carrying the checkmark, and clear the donor row's checkmark,
// so Apollo never visibly reports Outrun. Selecting Custom enables the runtime;
// selecting any stock theme writes AppColorTheme (the NSUserDefaults hook above
// then disables custom). This is the only "appColorTheme reader" worth shimming:
// the other ~80 readers are colour-production switch arms that must see the
// donor, and the light/dark determination is a separate ivar (apolloSpecific
// Theme) that the donor never touches.
// ---------------------------------------------------------------------------

// The picker's rows carry Theme Manager's three circles (background, accent,
// text) for the appearance on screen.
static BOOL PickerShowsDark(id vc) {
    return ((UIViewController *)vc).traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static UIImage *StockPickerDots(NSString *name, BOOL dark) {
    UIColor *background = nil, *accent = nil, *label = nil;
    if (!ApolloThemeStockPalette(name, dark, &background, &accent, &label)) return nil;
    return ApolloThemePaletteDotsImage(background, accent, label);
}

// Apollo draws its theme rows at a fixed 15pt over 13pt. Theme Manager's pages
// use the settings body and footnote styles, so the picker does too.
static void MatchSettingsRowTypography(UITableViewCell *cell) {
    cell.textLabel.font = ApolloSettingsFont(UIFontTextStyleBody, cell.traitCollection);
    cell.detailTextLabel.font = ApolloSettingsFont(UIFontTextStyleFootnote, cell.traitCollection);
}

// The custom theme in the slot for this appearance, else the active one.
static UIImage *CustomPickerDots(BOOL dark) {
    ApolloThemeStore *store = [ApolloThemeStore shared];
    ApolloThemeMode mode = dark ? ApolloThemeModeDark : ApolloThemeModeLight;
    NSDictionary *theme = [store themeForMode:mode] ?: [store activeTheme];
    ApolloCompiledTheme *compiled = theme
        ? [ApolloCompiledTheme compiledThemeWithInput:theme[@"input"]
                                              variant:ApolloThemeVariantFromKey(theme[@"variant"])
                                      advancedEnabled:[theme[kApolloThemeAdvancedOptionsEnabledKey] boolValue]]
        : nil;
    if (!compiled) {
        return ApolloThemePaletteDotsImage(UIColor.systemGroupedBackgroundColor, UIColor.systemPurpleColor,
                                           UIColor.labelColor);
    }
    return ApolloThemePaletteDotsImage(ApolloThemeUIColorFromRGB([compiled rgbForToken:ApolloThemeTokenBackground mode:mode]),
                                       ApolloThemeUIColorFromRGB([compiled rgbForToken:ApolloThemeTokenAccent mode:mode]),
                                       ApolloThemeUIColorFromRGB([compiled rgbForToken:ApolloThemeTokenLabel mode:mode]));
}

// ---------------------------------------------------------------------------
// App Appearance row: System / Light / Dark preview tiles, in place of the
// Light/Dark page's "Use System Light/Dark Mode" switch, and on Theme Manager.
// It changes the setting only through Apollo's own handlers: the switch
// action, then a tap on the (hidden) Light or Dark row.
// ---------------------------------------------------------------------------

typedef NS_ENUM(NSInteger, ApolloAppAppearance) {
    ApolloAppAppearanceSystem = 0,
    ApolloAppAppearanceLight,
    ApolloAppAppearanceDark,
};

static NSString *AppAppearanceTitle(ApolloAppAppearance appearance) {
    switch (appearance) {
        case ApolloAppAppearanceSystem: return @"System";
        case ApolloAppAppearanceLight: return @"Light";
        case ApolloAppAppearanceDark: return @"Dark";
    }
    return nil;
}

// Fixed sizes with no text style: the settings typography pass would resize a
// styled font to body text.
static UIFont *AppAppearanceFont(UIFont *base, CGFloat size, UIFontWeight weight) {
    if (!base.familyName.length || [base.fontName hasPrefix:@"."]) return [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *descriptor = [UIFontDescriptor fontDescriptorWithFontAttributes:@{
        UIFontDescriptorFamilyAttribute: base.familyName,
        UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(weight)},
    }];
    return [UIFont fontWithDescriptor:descriptor size:size];
}

static UIColor *AppAppearanceAccent(UIView *view) {
    return ApolloThemeAccentColor() ?: view.tintColor;
}

// One tile; VoiceOver activates it like a tap.
@interface ApolloAppAppearanceOption : UIView
@property (nonatomic) ApolloAppAppearance appearance;
@property (nonatomic, copy) void (^activateHandler)(ApolloAppAppearance appearance);
@end

@implementation ApolloAppAppearanceOption
- (BOOL)accessibilityActivate {
    if (self.activateHandler) self.activateHandler(self.appearance);
    return YES;
}
@end

// Preview tiles: a small drawing of each appearance, with a check below.

@interface ApolloAppAppearanceThumbnail : UIView
@property (nonatomic) ApolloAppAppearance appearance;
@end

static void DrawAppAppearanceScreen(CGRect bounds, BOOL dark, UIColor *accent) {
    CGFloat w = CGRectGetWidth(bounds), h = CGRectGetHeight(bounds);
    UIColor *background = dark ? UIColor.blackColor : [UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1.0];
    UIColor *card = dark ? [UIColor colorWithRed:0.110 green:0.110 blue:0.118 alpha:1.0] : UIColor.whiteColor;
    UIColor *ink = dark ? [UIColor colorWithWhite:1.0 alpha:0.9] : [UIColor colorWithWhite:0.11 alpha:0.9];
    UIColor *line = dark ? [UIColor colorWithWhite:1.0 alpha:0.24] : [UIColor colorWithWhite:0.0 alpha:0.14];
    [background setFill];
    UIRectFill(bounds);
    [ink setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.12, h * 0.08, w * 0.46, h * 0.05) cornerRadius:h * 0.025] fill];
    const CGFloat tops[3] = {0.19, 0.45, 0.71};
    for (NSUInteger i = 0; i < 3; i++) {
        CGRect cardRect = CGRectMake(w * 0.08, h * tops[i], w * 0.84, h * 0.21);
        [card setFill];
        [[UIBezierPath bezierPathWithRoundedRect:cardRect cornerRadius:w * 0.08] fill];
        CGFloat dot = h * 0.075;
        [(i == 0 ? accent : line) setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMinX(cardRect) + w * 0.08,
            CGRectGetMidY(cardRect) - dot / 2.0, dot, dot)] fill];
        [line setFill];
        CGFloat textX = CGRectGetMinX(cardRect) + w * 0.08 + dot + w * 0.07;
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(textX, CGRectGetMidY(cardRect) - h * 0.034, w * 0.4, h * 0.024)
                                    cornerRadius:h * 0.012] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(textX, CGRectGetMidY(cardRect) + h * 0.01, w * 0.26, h * 0.024)
                                    cornerRadius:h * 0.012] fill];
    }
}

@implementation ApolloAppAppearanceThumbnail

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.contentMode = UIViewContentModeRedraw;
    self.userInteractionEnabled = NO;
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGRect bounds = self.bounds;
    CGFloat radius = MIN(12.0, CGRectGetWidth(bounds) * 0.18);
    UIColor *accent = AppAppearanceAccent(self);
    UIColor *lightAccent = [accent resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight]];
    UIColor *darkAccent = [accent resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]];
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius] addClip];
    if (self.appearance != ApolloAppAppearanceDark) DrawAppAppearanceScreen(bounds, NO, lightAccent);
    if (self.appearance != ApolloAppAppearanceLight) {
        // System shows both halves of the same screen.
        if (self.appearance == ApolloAppAppearanceSystem) {
            UIRectClip(CGRectMake(CGRectGetMidX(bounds), 0.0, CGRectGetWidth(bounds) / 2.0, CGRectGetHeight(bounds)));
        }
        DrawAppAppearanceScreen(bounds, YES, darkAccent);
    }
    CGContextRestoreGState(context);
    // A hairline keeps the light screen from melting into a light cell.
    CGFloat hairline = 1.0 / MAX(1.0, self.traitCollection.displayScale);
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, hairline / 2.0, hairline / 2.0)
                                                       cornerRadius:radius];
    outline.lineWidth = hairline;
    [[UIColor.separatorColor resolvedColorWithTraitCollection:self.traitCollection] setStroke];
    [outline stroke];
}

@end

@interface ApolloAppAppearanceTilesControl : UIView
@property (nonatomic, copy) void (^selectHandler)(ApolloAppAppearance appearance);
- (void)setAppearance:(ApolloAppAppearance)appearance animated:(BOOL)animated;
- (void)applyFont:(UIFont *)font textColor:(UIColor *)textColor;
@end

@implementation ApolloAppAppearanceTilesControl {
    NSArray<ApolloAppAppearanceOption *> *_options;
    NSArray<UIView *> *_rings;
    NSArray<ApolloAppAppearanceThumbnail *> *_thumbnails;
    NSArray<UILabel *> *_labels;
    NSArray<UIImageView *> *_checks;
    UIColor *_textColor;
    UIFont *_baseFont;
    ApolloAppAppearance _appearance;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _textColor = UIColor.labelColor;
    NSMutableArray *options = [NSMutableArray array], *rings = [NSMutableArray array];
    NSMutableArray *thumbnails = [NSMutableArray array], *labels = [NSMutableArray array], *checks = [NSMutableArray array];
    __weak __typeof__(self) weakSelf = self;
    for (NSInteger i = 0; i < 3; i++) {
        ApolloAppAppearanceOption *option = [ApolloAppAppearanceOption new];
        option.appearance = (ApolloAppAppearance)i;
        option.isAccessibilityElement = YES;
        option.accessibilityLabel = AppAppearanceTitle(option.appearance);
        option.activateHandler = ^(ApolloAppAppearance appearance) { [weakSelf choose:appearance]; };
        [option addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(optionTapped:)]];

        UIView *ring = [UIView new];
        ring.translatesAutoresizingMaskIntoConstraints = NO;
        ring.userInteractionEnabled = NO;
        ring.layer.cornerRadius = 15.0;
        ring.layer.cornerCurve = kCACornerCurveContinuous;
        ring.layer.borderWidth = 2.5;
        ApolloAppAppearanceThumbnail *thumbnail = [ApolloAppAppearanceThumbnail new];
        thumbnail.translatesAutoresizingMaskIntoConstraints = NO;
        thumbnail.appearance = option.appearance;
        [ring addSubview:thumbnail];

        UILabel *label = [UILabel new];
        label.text = AppAppearanceTitle(option.appearance);
        label.textAlignment = NSTextAlignmentCenter;
        UIImageView *check = [UIImageView new];
        check.contentMode = UIViewContentModeCenter;
        check.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightRegular];

        UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[ring, label, check]];
        column.translatesAutoresizingMaskIntoConstraints = NO;
        column.axis = UILayoutConstraintAxisVertical;
        column.alignment = UIStackViewAlignmentCenter;
        column.spacing = 8.0;
        [column setCustomSpacing:5.0 afterView:label];
        column.userInteractionEnabled = NO;
        [option addSubview:column];
        [NSLayoutConstraint activateConstraints:@[
            [thumbnail.topAnchor constraintEqualToAnchor:ring.topAnchor constant:4.0],
            [thumbnail.bottomAnchor constraintEqualToAnchor:ring.bottomAnchor constant:-4.0],
            [thumbnail.leadingAnchor constraintEqualToAnchor:ring.leadingAnchor constant:4.0],
            [thumbnail.trailingAnchor constraintEqualToAnchor:ring.trailingAnchor constant:-4.0],
            [thumbnail.widthAnchor constraintEqualToConstant:58.0],
            [thumbnail.heightAnchor constraintEqualToConstant:92.0],
            [column.topAnchor constraintEqualToAnchor:option.topAnchor],
            [column.bottomAnchor constraintEqualToAnchor:option.bottomAnchor],
            [column.centerXAnchor constraintEqualToAnchor:option.centerXAnchor],
            [column.leadingAnchor constraintGreaterThanOrEqualToAnchor:option.leadingAnchor],
        ]];
        [options addObject:option];
        [rings addObject:ring];
        [thumbnails addObject:thumbnail];
        [labels addObject:label];
        [checks addObject:check];
    }
    _options = options;
    _rings = rings;
    _thumbnails = thumbnails;
    _labels = labels;
    _checks = checks;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:options];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.distribution = UIStackViewDistributionFillEqually;
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:self.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    ]];
    [self applyFont:[UIFont preferredFontForTextStyle:UIFontTextStyleBody] textColor:nil];
    return self;
}

- (void)optionTapped:(UITapGestureRecognizer *)tap {
    [self choose:((ApolloAppAppearanceOption *)tap.view).appearance];
}

- (void)choose:(ApolloAppAppearance)appearance {
    if (self.selectHandler) self.selectHandler(appearance);
}

- (void)setAppearance:(ApolloAppAppearance)appearance animated:(BOOL)animated {
    _appearance = appearance;
    if (!animated || !self.window) {
        [self updateColors];
        return;
    }
    [UIView transitionWithView:self duration:0.2
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{ [self updateColors]; } completion:nil];
}

- (void)applyFont:(UIFont *)font textColor:(UIColor *)textColor {
    _baseFont = font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _textColor = textColor ?: UIColor.labelColor;
    [self updateColors];
}

- (void)updateColors {
    UIColor *accent = AppAppearanceAccent(self);
    CGColorRef ring = [accent resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    for (NSUInteger i = 0; i < _options.count; i++) {
        BOOL selected = (ApolloAppAppearance)i == _appearance;
        _rings[i].layer.borderColor = selected ? ring : UIColor.clearColor.CGColor;
        _labels[i].font = AppAppearanceFont(_baseFont, 15.0, selected ? UIFontWeightSemibold : UIFontWeightRegular);
        _labels[i].textColor = _textColor;
        _checks[i].image = [UIImage systemImageNamed:selected ? @"checkmark.circle.fill" : @"circle"];
        _checks[i].tintColor = selected ? accent : UIColor.tertiaryLabelColor;
        _options[i].accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
        [_thumbnails[i] setNeedsDisplay];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateColors];
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    [self updateColors];
}

@end

// The row: icon, title and subtitle above the tiles.

@interface ApolloAppAppearanceCell : UITableViewCell
@property (nonatomic, copy) void (^selectionHandler)(ApolloAppAppearance appearance);
@property (nonatomic, copy) void (^changeHandler)(void);
- (void)setAppearance:(ApolloAppAppearance)appearance subtitle:(NSString *)subtitle animated:(BOOL)animated;
- (void)applyTitleFont:(UIFont *)font textColor:(UIColor *)textColor secondaryColor:(UIColor *)secondaryColor;
@end

@implementation ApolloAppAppearanceCell {
    UIImageView *_iconView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    ApolloAppAppearanceTilesControl *_control;
    ApolloAppAppearance _appearance;
    UISelectionFeedbackGenerator *_feedback;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.isAccessibilityElement = NO;
    _appearance = ApolloAppAppearanceSystem;
    UIView *content = self.contentView;

    _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"circle.lefthalf.filled"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightRegular]]];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeCenter;

    _titleLabel = [UILabel new];
    _titleLabel.text = @"App Appearance";
    _titleLabel.numberOfLines = 0;
    _subtitleLabel = [UILabel new];
    _subtitleLabel.numberOfLines = 0;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _subtitleLabel]];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2.0;

    _control = [ApolloAppAppearanceTilesControl new];
    _control.translatesAutoresizingMaskIntoConstraints = NO;
    __weak __typeof__(self) weakSelf = self;
    _control.selectHandler = ^(ApolloAppAppearance appearance) { [weakSelf selectAppearance:appearance]; };
    [_control setAppearance:_appearance animated:NO];

    [content addSubview:_iconView];
    [content addSubview:text];
    [content addSubview:_control];
    UILayoutGuide *margins = content.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:text.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:28.0],
        [text.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12.0],
        [text.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [text.topAnchor constraintEqualToAnchor:content.topAnchor constant:12.0],
        [_control.topAnchor constraintEqualToAnchor:text.bottomAnchor constant:14.0],
        [_control.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [_control.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [_control.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14.0],
    ]];
    [self applyTitleFont:[UIFont preferredFontForTextStyle:UIFontTextStyleBody] textColor:nil secondaryColor:nil];
    return self;
}

- (void)applyTitleFont:(UIFont *)font textColor:(UIColor *)textColor secondaryColor:(UIColor *)secondaryColor {
    if (!font) font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _titleLabel.font = font;
    _subtitleLabel.font = AppAppearanceFont(font, 13.0, UIFontWeightRegular);
    _subtitleLabel.textColor = secondaryColor ?: ApolloThemeSettingsSecondaryTextColor() ?: UIColor.secondaryLabelColor;
    _titleLabel.textColor = textColor ?: UIColor.labelColor;
    [_control applyFont:font textColor:textColor];
    _iconView.tintColor = AppAppearanceAccent(self);
}

- (void)setAppearance:(ApolloAppAppearance)appearance subtitle:(NSString *)subtitle animated:(BOOL)animated {
    _subtitleLabel.text = subtitle;
    if (appearance == _appearance) return;
    _appearance = appearance;
    [_control setAppearance:appearance animated:animated];
}

- (void)selectAppearance:(ApolloAppAppearance)appearance {
    if (appearance != _appearance) {
        if (!_feedback) _feedback = [UISelectionFeedbackGenerator new];
        [_feedback selectionChanged];
        [self setAppearance:appearance subtitle:_subtitleLabel.text animated:YES];
    }
    if (self.selectionHandler) self.selectionHandler(appearance);
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    _iconView.tintColor = AppAppearanceAccent(self);
}

@end

static const void *kAppAppearanceCellKey = &kAppAppearanceCellKey;

static long long NativeSectionWithRawTitle(id vc, UITableView *tv, NSString *wanted) {
    long long count = ((long long (*)(id, SEL, id))objc_msgSend)(vc, @selector(numberOfSectionsInTableView:), tv);
    for (long long section = 0; section < count; section++) {
        if (TitleIs(NativeScreenRawHeaderTitle(vc, tv, section), wanted)) return section;
    }
    return -1;
}

// Apollo's switch mode, in standard defaults: "manual" (or unset), "time" or "automatic".
static BOOL ThemeSwitchesManually(void) {
    NSString *mode = [NSUserDefaults.standardUserDefaults stringForKey:@"ThemeSwitchMode"];
    return !mode.length || [mode isEqualToString:@"manual"];
}

static ApolloAppAppearance CurrentAppAppearance(void) {
    NSUserDefaults *group = NativeThemeGroupDefaults();
    if ([group boolForKey:kUseSystemLightDarkModeKey]) return ApolloAppAppearanceSystem;
    return [[group stringForKey:@"Theme"] isEqualToString:@"dark"] ? ApolloAppAppearanceDark : ApolloAppAppearanceLight;
}

static NSString *AppAppearanceSubtitle(ApolloAppAppearance appearance) {
    switch (appearance) {
        case ApolloAppAppearanceSystem: return @"Follow device settings";
        case ApolloAppAppearanceLight:
            return ThemeSwitchesManually() ? @"Always use light appearance" : @"Light for now, switches automatically";
        case ApolloAppAppearanceDark:
            return ThemeSwitchesManually() ? @"Always use dark appearance" : @"Dark for now, switches automatically";
    }
    return nil;
}

static void SelectNativeThemeRow(id vc, UITableView *tv, long long section, NSInteger row) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(vc, @selector(tableView:didSelectRowAtIndexPath:), tv,
        [NSIndexPath indexPathForRow:row inSection:section]);
}

static void ApplyAppAppearance(id vc, UITableView *tv, ApolloAppAppearance appearance) {
    SEL toggle = @selector(useSystemLightDarkModeToggled:);
    if (![vc respondsToSelector:toggle]) return;
    BOOL followsSystem = [NativeThemeGroupDefaults() boolForKey:kUseSystemLightDarkModeKey];
    ApolloLog(@"ThemeManager: App Appearance -> %ld (system was %d)", (long)appearance, followsSystem);
    if (appearance == ApolloAppAppearanceSystem) {
        if (followsSystem) return;
        UISwitch *on = [UISwitch new];
        on.on = YES;
        ((void (*)(id, SEL, id))objc_msgSend)(vc, toggle, on);
        return;
    }
    if (followsSystem) {
        // Apollo reads the switch's isOn, saves it, sets the window style and reloads.
        UISwitch *off = [UISwitch new];
        off.on = NO;
        ((void (*)(id, SEL, id))objc_msgSend)(vc, toggle, off);
    }
    // Apollo only lists Light and Dark while switching manually. Its "Manually"
    // row is the first in Switch Mode.
    if (!ThemeSwitchesManually()) {
        long long switchMode = NativeSectionWithRawTitle(vc, tv, @"Switch Mode");
        if (switchMode >= 0) SelectNativeThemeRow(vc, tv, switchMode, 0);
    }
    // With Use System off, "Light/Dark Mode" heads the Light (row 0) and Dark (row 1) list.
    long long list = NativeSectionWithRawTitle(vc, tv, @"Light/Dark Mode");
    if (list < 0) {
        ApolloLog(@"ThemeManager: App Appearance found no Light/Dark list");
        [tv reloadData];
        return;
    }
    SelectNativeThemeRow(vc, tv, list, appearance == ApolloAppAppearanceDark ? 1 : 0);
}

// Theme Manager's copy of the row. Apollo's handlers live on its Light/Dark
// screen, so a hidden one makes the change. Its window is nil, so the style
// override Apollo would set on it goes on the host's window instead.
static void ApplyAppAppearanceFromHost(UIViewController *host, ApolloAppAppearance appearance) {
    UIViewController *native = StageNativeThemeScreen(ApolloNativeThemeScreenOptions);
    UITableView *tv = native ? ApolloObjectIvar(native, "tableView") : nil;
    if (![tv isKindOfClass:UITableView.class]) {
        ApolloLog(@"ThemeManager: App Appearance found no native Light/Dark screen");
        return;
    }
    ApplyAppAppearance(native, tv, appearance);
    UIUserInterfaceStyle style = UIUserInterfaceStyleUnspecified;
    if (appearance == ApolloAppAppearanceLight) style = UIUserInterfaceStyleLight;
    if (appearance == ApolloAppAppearanceDark) style = UIUserInterfaceStyleDark;
    host.view.window.overrideUserInterfaceStyle = style;
}

extern "C" UITableViewCell *ApolloThemeAppAppearanceCell(UIViewController *host, UIColor *textColor,
                                                         UIColor *secondaryColor, void (^didChange)(void)) {
    ApolloAppAppearanceCell *cell = objc_getAssociatedObject(host, kAppAppearanceCellKey);
    if (!cell) {
        cell = [[ApolloAppAppearanceCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        __weak UIViewController *weakHost = host;
        __weak ApolloAppAppearanceCell *weakCell = cell;
        cell.selectionHandler = ^(ApolloAppAppearance appearance) {
            UIViewController *strongHost = weakHost;
            if (!strongHost) return;
            ApplyAppAppearanceFromHost(strongHost, appearance);
            ApolloAppAppearance now = CurrentAppAppearance();
            ApolloAppAppearanceCell *strongCell = weakCell;
            [strongCell setAppearance:now subtitle:AppAppearanceSubtitle(now) animated:YES];
            if (strongCell.changeHandler) strongCell.changeHandler();
        };
        objc_setAssociatedObject(host, kAppAppearanceCellKey, cell, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    cell.changeHandler = didChange;
    [cell applyTitleFont:[UIFont preferredFontForTextStyle:UIFontTextStyleBody] textColor:textColor secondaryColor:secondaryColor];
    ApolloAppAppearance appearance = CurrentAppAppearance();
    [cell setAppearance:appearance subtitle:AppAppearanceSubtitle(appearance) animated:NO];
    return cell;
}

// Apollo's Quick Switch (long-press the navigation bar to flip light and dark)
// exists only while Light or Dark is picked. Theme Manager shows it as the App
// Appearance card's second row.
static NSString * const kQuickSwitchKey = @"ThemeToggleGestureEnabled";

extern "C" BOOL ApolloThemeQuickSwitchAvailable(void) {
    return CurrentAppAppearance() != ApolloAppAppearanceSystem;
}

static UIViewController *StageOptionsScreen(UITableView **tableOut) {
    UIViewController *native = StageNativeThemeScreen(ApolloNativeThemeScreenOptions);
    UITableView *tv = native ? ApolloObjectIvar(native, "tableView") : nil;
    if (![tv isKindOfClass:UITableView.class]) return nil;
    *tableOut = tv;
    return native;
}

static UIViewController *StageQuickSwitchScreen(UITableView **tableOut, long long *sectionOut) {
    UIViewController *native = StageOptionsScreen(tableOut);
    *sectionOut = native ? NativeSectionWithRawTitle(native, *tableOut, @"Quick Switch") : -1;
    return native;
}

static UISwitch *FirstSwitchIn(UIView *view) {
    if ([view isKindOfClass:UISwitch.class]) return (UISwitch *)view;
    for (UIView *sub in view.subviews) {
        UISwitch *found = FirstSwitchIn(sub);
        if (found) return found;
    }
    return nil;
}

// A cell's accessory view joins its view tree only once the cell lays out.
static UISwitch *NativeCellSwitch(UITableViewCell *cell) {
    return FirstSwitchIn(cell.accessoryView) ?: FirstSwitchIn(cell);
}

static UITableViewCell *NativeOptionsCell(UIViewController *native, UITableView *tv, long long section, long long row) {
    return ((UITableViewCell *(*)(id, SEL, id, id))objc_msgSend)(native,
        @selector(tableView:cellForRowAtIndexPath:), tv, [NSIndexPath indexPathForRow:row inSection:section]);
}

static NSString *NativeCellTitle(UITableViewCell *cell) {
    if (cell.textLabel.text.length) return cell.textLabel.text;
    for (UIView *sub in cell.contentView.subviews) {
        if ([sub isKindOfClass:UILabel.class] && ((UILabel *)sub).text.length) return ((UILabel *)sub).text;
    }
    return nil;
}

extern "C" BOOL ApolloThemeQuickSwitchEnabled(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:kQuickSwitchKey];
    if (stored) return [stored boolValue];
    // Never set: Apollo's own row shows its default.
    UITableView *tv = nil;
    long long section = -1;
    UIViewController *native = StageQuickSwitchScreen(&tv, &section);
    if (!native || section < 0) return NO;
    UISwitch *sw = NativeCellSwitch(NativeOptionsCell(native, tv, section, 0));
    if (!sw) ApolloLog(@"ThemeManager: Quick Switch default not found");
    return sw.isOn;
}

// Apollo's handler saves the setting and adds or removes the gesture.
extern "C" void ApolloThemeSetQuickSwitchEnabled(BOOL enabled) {
    UITableView *tv = nil;
    long long section = -1;
    UIViewController *native = StageQuickSwitchScreen(&tv, &section);
    SEL toggle = @selector(quickSwitchGestureEnablerToggled:);
    if (![native respondsToSelector:toggle]) {
        ApolloLog(@"ThemeManager: Quick Switch handler not found");
        return;
    }
    UISwitch *sw = [UISwitch new];
    sw.on = enabled;
    ((void (*)(id, SEL, id))objc_msgSend)(native, toggle, sw);
    ApolloLog(@"ThemeManager: Quick Switch -> %d", enabled);
}

// Apollo's Dark Mode rows: Pure Black Dark Mode, plus Reduce Smearing and
// PURER Black while it's on. Theme Manager lists them under Options, read from
// Apollo's own cells so the titles, the conditional rows and the defaults
// match. Each entry is @{@"title": NSString, @"on": NSNumber}.
static void EachDarkModeRow(BOOL (^body)(NSString *title, UISwitch *sw)) {
    UITableView *tv = nil;
    UIViewController *native = StageOptionsScreen(&tv);
    if (!native) {
        ApolloLog(@"ThemeManager: Dark Mode rows found no native Light/Dark screen");
        return;
    }
    long long sections = ((long long (*)(id, SEL, id))objc_msgSend)(native, @selector(numberOfSectionsInTableView:), tv);
    long long section = sections - 1;
    if (!IsPureBlackSection(native, tv, section)) return;
    long long rows = ((long long (*)(id, SEL, id, long long))objc_msgSend)(native,
        @selector(tableView:numberOfRowsInSection:), tv, section);
    for (long long row = 0; row < rows; row++) {
        UITableViewCell *cell = NativeOptionsCell(native, tv, section, row);
        NSString *title = NativeCellTitle(cell);
        UISwitch *sw = NativeCellSwitch(cell);
        if (!title.length || !sw) {
            ApolloLog(@"ThemeManager: Dark Mode row %lld has no title or switch (%@)", row, NSStringFromClass(cell.class));
            continue;
        }
        if (!body(title, sw)) return;
    }
}

extern "C" NSArray<NSDictionary *> *ApolloThemeDarkModeOptions(void) {
    NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
    EachDarkModeRow(^BOOL(NSString *title, UISwitch *sw) {
        [options addObject:@{@"title": title, @"on": @(sw.isOn)}];
        return YES;
    });
    return options;
}

// Flips Apollo's own switch so its handler saves the setting and restyles.
extern "C" void ApolloThemeSetDarkModeOption(NSString *title, BOOL on) {
    __block BOOL found = NO;
    EachDarkModeRow(^BOOL(NSString *rowTitle, UISwitch *sw) {
        if (![rowTitle isEqualToString:title]) return YES;
        found = YES;
        sw.on = on;
        [sw sendActionsForControlEvents:UIControlEventValueChanged];
        return NO;
    });
    ApolloLog(@"ThemeManager: Dark Mode option %@ -> %d%@", title, on, found ? @"" : @" (row not found)");
}

%hook _TtC6Apollo27SettingsThemeViewController

- (void)viewDidLoad {
    %orig;
    if (sPendingNativeScreenMode != ApolloNativeThemeScreenFull) {
        objc_setAssociatedObject(self, kNativeScreenModeKey,
                                 @(sPendingNativeScreenMode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sPendingNativeScreenMode = ApolloNativeThemeScreenFull;
    }
    CollapseHiddenNativeSections(self);
    ApolloThemePickerUpdateBoopButton((UIViewController *)self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    ApolloThemePickerUpdateBoopButton((UIViewController *)self);
}


- (void)viewDidLayoutSubviews {
    %orig;
    // Rotation does not call viewWillAppear. Coalesce the refresh outside the
    // layout pass so updating native navigation items cannot recurse into it.
    if ([objc_getAssociatedObject(self, &kThemePickerBoopRefreshScheduledKey) boolValue]) return;
    objc_setAssociatedObject(self, &kThemePickerBoopRefreshScheduledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakController = (UIViewController *)self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *controller = weakController;
        if (!controller) return;
        objc_setAssociatedObject(controller, &kThemePickerBoopRefreshScheduledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApolloThemePickerUpdateBoopButton(controller);
    });
}

- (long long)tableView:(UITableView *)tv numberOfRowsInSection:(long long)section {
    if (!NativeScreenSectionVisible(self, tv, section)) return 0;
    long long n = %orig;
    if (section == 0) n += 1; // injected "Custom" row
    return n;
}

- (id)tableView:(UITableView *)tv titleForHeaderInSection:(long long)section {
    id title = %orig;
    if (sRawHeaderTitleQuery) return title; // classification query — unfiltered
    NSString *t = [title isKindOfClass:NSString.class] ? title : nil;
    if (!NativeScreenSectionVisibleWithTitle(self, tv, section, t)) return nil;
    return title;
}

- (id)tableView:(UITableView *)tv viewForFooterInSection:(long long)section {
    if (!NativeScreenSectionVisible(self, tv, section)) return nil;
    return %orig;
}

- (id)tableView:(UITableView *)tv titleForFooterInSection:(long long)section {
    if (!NativeScreenSectionVisible(self, tv, section)) return nil;
    return %orig;
}

// The class relies on UIKit's defaults for header/footer heights, which keep
// grouped spacing even for a 0-row nil-title section. These %new delegate
// methods collapse hidden sections and defer to automatic sizing everywhere
// else (identical to the methods not existing). A header of exactly 0 also
// skips the table's 12pt sectionHeaderTopPadding; 0.001 would get it.
// UIKit sizes a title header from a fresh view before willDisplayHeaderView
// restyles it, then from the restyled view it reuses on a later reload, so the
// first tap that reloaded the table moved every section (51.67pt to 38pt on the
// Duo cover). Handing UIKit an already styled header keeps the two the same.
// Nil keeps the plain title header: the full screen, hidden sections, and
// systems before 26, which don't restyle headers.
%new
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(long long)section {
    if (@available(iOS 26.0, *)) {} else { return nil; }
    if (NativeScreenModeFor(self) == ApolloNativeThemeScreenFull) return nil;
    id title = ((id (*)(id, SEL, id, long long))objc_msgSend)(self, @selector(tableView:titleForHeaderInSection:), tv, section);
    if (![title isKindOfClass:NSString.class] || ![title length]) return nil;
    static NSString *const kReuse = @"ApolloNativeThemeHeader";
    UITableViewHeaderFooterView *header = [tv dequeueReusableHeaderFooterViewWithIdentifier:kReuse]
        ?: [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:kReuse];
    UIListContentConfiguration *configuration = [UIListContentConfiguration groupedHeaderConfiguration];
    configuration.text = title;
    header.contentConfiguration = configuration;
    ApolloSettingsApplySectionHeaderTypography(header);
    return header;
}

%new
- (double)tableView:(UITableView *)tv heightForHeaderInSection:(long long)section {
    if (!NativeScreenSectionVisible(self, tv, section)) return 0.0;
    return UITableViewAutomaticDimension;
}

%new
- (double)tableView:(UITableView *)tv heightForFooterInSection:(long long)section {
    if (!NativeScreenSectionVisible(self, tv, section)) return 0.001;
    return UITableViewAutomaticDimension;
}

- (id)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    BOOL enabled = [ApolloThemeStore shared].customThemeEnabled;
    if (ip.section == 0 && ip.row == 0) {
        // Borrow a stock theme cell so it inherits Apollo's styling, then restyle.
        UITableViewCell *cell = %orig(tv, [NSIndexPath indexPathForRow:0 inSection:0]);
        cell.accessoryView = nil;
        cell.textLabel.text = @"Custom";
        if (cell.detailTextLabel) {
            ApolloThemeStore *store = [ApolloThemeStore shared];
            NSDictionary *active = [store activeTheme];
            NSString *name = [active[@"name"] isKindOfClass:NSString.class] ? active[@"name"] : nil;
            cell.detailTextLabel.text = (enabled && name.length)
                ? [NSString stringWithFormat:@"%@ active from Theme Manager", name]
                : @"Selected from Theme Manager";
        }
        cell.imageView.image = CustomPickerDots(PickerShowsDark(self));
        cell.accessoryType = enabled ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.accessibilityLabel = @"Custom";
        MatchSettingsRowTypography(cell);
        return cell;
    }
    if (ip.section == 0) {
        UITableViewCell *cell = %orig(tv, [NSIndexPath indexPathForRow:ip.row - 1 inSection:0]);
        // While Custom is active, clear the donor (Outrun) row's checkmark so only
        // Custom reads as selected.
        if (enabled) { cell.accessoryType = UITableViewCellAccessoryNone; cell.accessoryView = nil; }
        UIImage *dots = StockPickerDots(cell.textLabel.text, PickerShowsDark(self));
        if (dots) {
            cell.imageView.image = dots;
        } else {
            ApolloLog(@"ThemeUI: no stock palette for picker row %ld", (long)ip.row);
        }
        MatchSettingsRowTypography(cell);
        return cell;
    }
    return %orig;
}

- (double)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0 && ip.row == 0) return %orig(tv, [NSIndexPath indexPathForRow:0 inSection:0]);
    if (ip.section == 0) return %orig(tv, [NSIndexPath indexPathForRow:ip.row - 1 inSection:0]);
    return %orig;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0 && ip.row == 0) {            // Custom selected
        [tv deselectRowAtIndexPath:ip animated:YES];
        ApolloThemeStore *store = [ApolloThemeStore shared];
        if ([store runtimeDisabledDueToCrash]) [store clearCrashDisable];
        if ([store allThemes].count == 0)
            [store createThemeNamed:@"My Theme"
                               input:nil
                             variant:ApolloThemeVariantBalanced
              advancedOptionsEnabled:NO
                           generation:nil];
        ApolloThemeRuntimeEnable();
        [tv reloadData];
        ApolloThemePickerRestoreDuoTabMetrics();
        return;
    }
    if (ip.section == 0) {                           // stock theme selected
        if ([ApolloThemeStore shared].customThemeEnabled) ApolloThemeRuntimeDisable();
        sStockThemePickInProgress = YES;
        %orig(tv, [NSIndexPath indexPathForRow:ip.row - 1 inSection:0]);
        sStockThemePickInProgress = NO;
        [tv reloadData];
        ApolloThemePickerRestoreDuoTabMetrics();
        return;
    }
    %orig;
}

%end

// The theme editor draws in the appearance its Light/Dark switch picks, not
// the app's, so its status bar follows it while it's on top.
%hook _TtC6Apollo26ApolloNavigationController

- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *top = ((UINavigationController *)self).topViewController;
    if ([top isKindOfClass:[ApolloThemeManagerViewController class]] &&
        ((ApolloThemeManagerViewController *)top).isEditor) return top;
    return %orig;
}

%end

// Install explicitly even when the native class inherits (or omits) the
// optional delegate callback; Logos cannot replace a nonexistent method.
static NSMutableDictionary<NSString *, NSValue *> *sSettingsHeaderDisplayOriginals;
static void ApolloNativeThemeHeaderDisplay(id owner, SEL selector, UITableView *table, UIView *view, NSInteger section) {
    void (*original)(id, SEL, UITableView *, UIView *, NSInteger) =
        (void (*)(id, SEL, UITableView *, UIView *, NSInteger))[sSettingsHeaderDisplayOriginals[NSStringFromClass([owner class])] pointerValue];
    if (original) original(owner, selector, table, view, section);
    ApolloSettingsApplySectionHeaderTypography(view);
}
static void InstallNativeThemeHeaderTypography(void) {
    if (@available(iOS 26.0, *)) {} else { return; }
    sSettingsHeaderDisplayOriginals = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"Apollo.SettingsThemeViewController",
                             @"Apollo.SettingsAppIconViewController",
                             @"Apollo.SettingsCommunityIconPackViewController"]) {
        Class cls = objc_getClass(name.UTF8String);
        if (!cls) continue;
        SEL selector = @selector(tableView:willDisplayHeaderView:forSection:);
        Method method = class_getInstanceMethod(cls, selector);
        if (method) sSettingsHeaderDisplayOriginals[name] = [NSValue valueWithPointer:(const void *)method_getImplementation(method)];
        if (!class_addMethod(cls, selector, (IMP)ApolloNativeThemeHeaderDisplay, "v@:@@q"))
            class_replaceMethod(cls, selector, (IMP)ApolloNativeThemeHeaderDisplay, "v@:@@q");
    }
}

%ctor {
    @autoreleasepool {
        InstallAppearanceHooks();
        InstallNativeThemeHeaderTypography();
    }
}
