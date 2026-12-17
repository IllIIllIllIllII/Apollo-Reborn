#import "ApolloDuoAccountNavigation.h"
#import "ApolloDuoPaneDrag.h"

static NSArray<NSArray<NSString *> *> *ApolloDuoAccountPanelGroupOrder(void) {
    return @[
        @[@"Posts", @"Comments", @"Saved"],
        @[@"Upvoted", @"Downvoted", @"Hidden", @"Hidden & Deleted", @"Recently Read"],
        @[@"Friends", @"Multireddits", @"Trophies"],
        @[@"Moderator Zone"],
    ];
}

BOOL ApolloDuoAccountSectionIsPrivate(NSString *title) {
    // Hidden & Deleted is an archive of any user's removed posts, so it is
    // not one of them.
    static NSSet<NSString *> *privateTitles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        privateTitles = [NSSet setWithArray:@[@"Saved", @"Upvoted", @"Downvoted", @"Hidden", @"Recently Read",
                                        @"Friends", @"Moderator Zone"]];
    });
    return [privateTitles containsObject:title];
}

NSArray<NSArray<NSString *> *> *ApolloDuoAccountPanelGroups(NSArray<NSString *> *offered, BOOL ownProfile) {
    NSMutableOrderedSet<NSString *> *remaining = [NSMutableOrderedSet orderedSet];
    for (NSString *title in offered) {
        if (![title isKindOfClass:NSString.class] || !title.length || [title isEqualToString:@"Overview"]) continue;
        if (!ownProfile && ApolloDuoAccountSectionIsPrivate(title)) continue;
        [remaining addObject:title];
    }
    NSMutableArray<NSArray<NSString *> *> *groups = [NSMutableArray array];
    NSArray<NSArray<NSString *> *> *order = ApolloDuoAccountPanelGroupOrder();
    NSMutableSet<NSString *> *known = [NSMutableSet set];
    for (NSArray<NSString *> *group in order) [known addObjectsFromArray:group];
    for (NSUInteger index = 0; index < order.count; index++) {
        NSMutableArray<NSString *> *group = [NSMutableArray array];
        for (NSString *title in order[index]) {
            if ([remaining containsObject:title]) [group addObject:title];
        }
        // A section the order doesn't know yet joins the people/lists group,
        // ahead of moderation, in the menu's order.
        if (index == 2) {
            for (NSString *title in remaining) if (![known containsObject:title]) [group addObject:title];
        }
        if (group.count) [groups addObject:group];
    }
    return groups;
}

ApolloDuoAccountSelection ApolloDuoAccountSelectionFor(NSString *title, NSString *current, BOOL atSectionRoot,
                                                       BOOL remembered) {
    if (!title.length) return ApolloDuoAccountSelectionProfile;
    if (current && [title isEqualToString:current]) {
        // From a page opened inside the section, its own row goes back to
        // the section as it was left.
        return atSectionRoot || !remembered ? ApolloDuoAccountSelectionDismiss : ApolloDuoAccountSelectionReuse;
    }
    return remembered ? ApolloDuoAccountSelectionReuse : ApolloDuoAccountSelectionOpen;
}

NSArray *ApolloDuoAccountStackForSection(id root, id section) {
    if (!root) return @[];
    return section && section != root ? @[root, section] : @[root];
}

NSArray *ApolloDuoAccountStackForPush(NSArray *stack, id page) {
    if (!page || [stack indexOfObjectIdenticalTo:page] != NSNotFound) return stack ?: @[];
    return [(stack ?: @[]) arrayByAddingObject:page];
}

NSArray *ApolloDuoAccountStackForBack(NSArray *stack) {
    if (stack.count < 2) return stack ?: @[];
    return [stack subarrayWithRange:NSMakeRange(0, stack.count - 1)];
}

BOOL ApolloDuoAccountShowsFullScreen(NSUInteger pageCount) {
    return pageCount > 1;
}

BOOL ApolloDuoAccountShowsEdgeTab(NSUInteger pageCount, BOOL topIsSection, BOOL presenting, BOOL transitioning) {
    return pageCount == 2 && topIsSection && !presenting && !transitioning;
}

NSString *ApolloDuoAccountSectionScope(NSString *account, NSString *profile) {
    // Reddit usernames are case-insensitive.
    return [NSString stringWithFormat:@"%@\n%@", account.lowercaseString ?: @"", profile.lowercaseString ?: @""];
}

@implementation ApolloDuoAccountSectionMemory {
    NSMutableDictionary<NSString *, id> *_pages;
    NSString *_scope;
}
- (instancetype)init {
    if ((self = [super init])) _pages = [NSMutableDictionary dictionary];
    return self;
}
- (NSString *)scope { return _scope; }
- (NSUInteger)count { return _pages.count; }
- (void)adoptScope:(NSString *)scope {
    if (_scope && ![_scope isEqualToString:scope]) [_pages removeAllObjects];
    _scope = [scope copy];
}
- (void)remember:(id)page title:(NSString *)title scope:(NSString *)scope {
    if (!page || !title.length || !scope) return;
    [self adoptScope:scope];
    _pages[title] = page;
}
- (id)pageForTitle:(NSString *)title scope:(NSString *)scope offered:(NSArray<NSString *> *)offered {
    if (!title.length || !scope) return nil;
    [self pruneForScope:scope offered:offered];
    return _pages[title];
}
- (void)pruneForScope:(NSString *)scope offered:(NSArray<NSString *> *)offered {
    if (!scope) return;
    [self adoptScope:scope];
    NSSet<NSString *> *available = [NSSet setWithArray:offered ?: @[]];
    for (NSString *title in _pages.allKeys) {
        if (![available containsObject:title]) [_pages removeObjectForKey:title];
    }
}
- (void)forget:(NSString *)title {
    if (title) [_pages removeObjectForKey:title];
}
- (void)forgetAll {
    [_pages removeAllObjects];
    _scope = nil;
}
- (NSArray *)allPages { return _pages.allValues; }
@end

CGFloat ApolloDuoPanelDragProgress(CGFloat start, CGFloat inward, CGFloat travel) {
    if (!(travel > 0)) return start > 0.5 ? 1 : 0;
    CGFloat progress = start + inward / travel;
    return progress < 0 ? 0 : progress > 1 ? 1 : progress;
}

BOOL ApolloDuoPanelDragEndsOpen(BOOL startedOpen, CGFloat progress, CGFloat inwardVelocity, CGFloat travel,
                                BOOL cancelled) {
    if (cancelled) return startedOpen;
    if (!(travel > 0)) return startedOpen;
    if (startedOpen) {
        double closed = (1.0 - progress) * travel;
        return !ApolloDuoDragCommits(closed, travel, -inwardVelocity);
    }
    return ApolloDuoDragCommits(progress * travel, travel, inwardVelocity);
}

static CGRect ApolloDuoMirror(CGRect rect, CGRect bounds, BOOL rtl) {
    if (!rtl) return rect;
    rect.origin.x = CGRectGetMinX(bounds) + CGRectGetMaxX(bounds) - CGRectGetMaxX(rect);
    return rect;
}

ApolloDuoAccountSidebarGeometry ApolloDuoAccountSidebarGeometryFor(CGRect bounds, CGFloat safeTop, CGFloat safeLeft,
                                                                   CGFloat safeBottom, CGFloat safeRight, BOOL rtl,
                                                                   CGFloat displayRadius, CGFloat textScale) {
    ApolloDuoAccountSidebarGeometry geometry = {0};
    // Lay everything out from the leading edge, then mirror.
    CGFloat leadingInset = MAX(0, rtl ? safeRight : safeLeft);
    CGFloat trailingInset = MAX(0, rtl ? safeLeft : safeRight);
    CGFloat scale = textScale > 0 ? MIN(MAX(textScale, 1), 1.35) : 1;
    // A 44pt hit target or more on screen: the avatar over an inward chevron.
    const CGFloat tabWidth = 46, tabHeight = 66, bleed = 24;
    CGFloat safeHeight = MAX(0, CGRectGetHeight(bounds) - safeTop - safeBottom);
    CGFloat centerY = CGRectGetMinY(bounds) + safeTop + safeHeight * 0.45;
    CGFloat tabY = MIN(MAX(centerY - tabHeight / 2, CGRectGetMinY(bounds) + safeTop + 8),
                       CGRectGetMaxY(bounds) - safeBottom - 8 - tabHeight);
    CGFloat edge = CGRectGetMinX(bounds);
    CGRect visible = CGRectMake(edge + leadingInset, tabY, tabWidth, tabHeight);
    // Flush with the display edge, unless the leading safe area holds the
    // rail (RTL): then the tab floats beside it rather than under it.
    CGRect tab = leadingInset < 1 ? CGRectMake(edge - bleed, tabY, bleed + tabWidth, tabHeight) : visible;
    // The panel floats 12pt inside the display, like the subreddit drawer,
    // and follows the display's corners when it can.
    CGFloat margin = 12;
    CGFloat top = CGRectGetMinY(bounds) + MAX(margin, safeTop + 6);
    CGFloat bottom = CGRectGetMaxY(bounds) - MAX(margin, safeBottom + 6);
    CGFloat available = CGRectGetWidth(bounds) - leadingInset - trailingInset - margin * 2;
    CGFloat width = MIN(MAX(0, available), MIN(300 * scale, MAX(0, CGRectGetWidth(bounds) * 0.86)));
    CGRect panel = CGRectMake(edge + leadingInset + margin, top, width, MAX(0, bottom - top));
    geometry.tab = ApolloDuoMirror(tab, bounds, rtl);
    geometry.tabVisible = ApolloDuoMirror(visible, bounds, rtl);
    geometry.panel = ApolloDuoMirror(panel, bounds, rtl);
    geometry.tabRadius = 22;
    geometry.panelRadius = displayRadius > 40 ? displayRadius - margin : 28;
    geometry.reserve = tabWidth + 6;
    return geometry;
}
