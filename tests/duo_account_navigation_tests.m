// Host checks for the open Duo profile's full-screen sections and sidebar
// (src/ApolloDuoAccountNavigation.m).
#import "ApolloDuoAccountNavigation.h"
#include <stdio.h>

static int failures;
#define CHECK(condition, message) do { \
    if (!(condition)) { fprintf(stderr, "FAIL %s:%d %s\n", __FILE__, __LINE__, message); failures++; } \
} while (0)

static void testGroups(void) {
    NSArray *own = ApolloDuoAccountPanelGroups(@[@"Posts", @"Comments", @"Saved", @"Hidden & Deleted", @"Upvoted",
                                                 @"Downvoted", @"Recently Read", @"Friends", @"Trophies",
                                                 @"Moderator Zone", @"Overview", @"Posts"], YES);
    NSArray *expected = @[@[@"Posts", @"Comments", @"Saved"],
                          @[@"Upvoted", @"Downvoted", @"Hidden & Deleted", @"Recently Read"],
                          @[@"Friends", @"Trophies"], @[@"Moderator Zone"]];
    CHECK([own isEqualToArray:expected], "own profile groups keep the native order, once each, no Overview");

    // Another user's profile offers fewer rows and never your private lists,
    // even if they were passed in.
    NSArray *visited = ApolloDuoAccountPanelGroups(@[@"Posts", @"Comments", @"Multireddits", @"Trophies", @"Saved",
                                                     @"Upvoted", @"Friends", @"Moderator Zone", @"Hidden & Deleted"], NO);
    NSArray *visitedExpected = @[@[@"Posts", @"Comments"], @[@"Hidden & Deleted"], @[@"Multireddits", @"Trophies"]];
    CHECK([visited isEqualToArray:visitedExpected], "visited profile drops private sections");

    NSArray *unknown = ApolloDuoAccountPanelGroups(@[@"Posts", @"Gilded"], YES);
    CHECK([unknown isEqualToArray:(@[@[@"Posts"], @[@"Gilded"]])], "an unknown section is shown, not dropped");
    CHECK(ApolloDuoAccountPanelGroups(@[], YES).count == 0, "no offered sections, no groups");
}

static void testSelection(void) {
    CHECK(ApolloDuoAccountSelectionFor(@"Posts", @"Posts", YES, YES) == ApolloDuoAccountSelectionDismiss,
          "reselecting the current section only dismisses");
    CHECK(ApolloDuoAccountSelectionFor(@"Posts", @"Posts", YES, NO) == ApolloDuoAccountSelectionDismiss,
          "reselecting the current section never reopens it");
    CHECK(ApolloDuoAccountSelectionFor(nil, @"Posts", YES, NO) == ApolloDuoAccountSelectionProfile,
          "View Profile returns to the profile");
    CHECK(ApolloDuoAccountSelectionFor(@"Comments", @"Posts", YES, NO) == ApolloDuoAccountSelectionOpen,
          "a new sibling opens through its native row");
    CHECK(ApolloDuoAccountSelectionFor(@"Comments", @"Posts", YES, YES) == ApolloDuoAccountSelectionReuse,
          "a sibling opened before is reused");
    CHECK(ApolloDuoAccountSelectionFor(@"Posts", nil, NO, NO) == ApolloDuoAccountSelectionOpen,
          "from the profile a section opens");
}

static void testStacks(void) {
    NSObject *root = [NSObject new], *posts = [NSObject new], *saved = [NSObject new];
    NSObject *comments = [NSObject new], *thread = [NSObject new], *link = [NSObject new];
    // Posts -> Saved -> Comments: each section replaces the last, so Back
    // never walks through Saved and Posts.
    NSArray *stack = ApolloDuoAccountStackForSection(root, posts);
    stack = ApolloDuoAccountStackForSection(root, saved);
    stack = ApolloDuoAccountStackForSection(root, comments);
    CHECK([stack isEqualToArray:(@[root, comments])], "sections replace each other");
    CHECK([ApolloDuoAccountStackForBack(stack) isEqualToArray:@[root]], "Back from a section is the profile");

    // A thread and a link inside it are pushes on top of the section.
    stack = ApolloDuoAccountStackForPush(stack, thread);
    stack = ApolloDuoAccountStackForPush(stack, link);
    CHECK([stack isEqualToArray:(@[root, comments, thread, link])], "content links push");
    CHECK([ApolloDuoAccountStackForPush(stack, link) isEqualToArray:stack], "a page already shown is not pushed twice");
    stack = ApolloDuoAccountStackForBack(stack);
    CHECK([stack isEqualToArray:(@[root, comments, thread])], "Back from a link returns to the thread");
    stack = ApolloDuoAccountStackForBack(ApolloDuoAccountStackForBack(stack));
    CHECK([stack isEqualToArray:@[root]], "Back twice from the thread reaches the profile");
    CHECK([ApolloDuoAccountStackForBack(stack) isEqualToArray:@[root]], "Back never goes below the profile");
    CHECK([ApolloDuoAccountStackForSection(root, nil) isEqualToArray:@[root]], "View Profile is the profile alone");
    CHECK([ApolloDuoAccountStackForSection(root, root) isEqualToArray:@[root]], "the profile is never its own section");

    CHECK(!ApolloDuoAccountShowsFullScreen(1), "the profile keeps its header and column");
    CHECK(ApolloDuoAccountShowsFullScreen(2) && ApolloDuoAccountShowsFullScreen(4), "anything above it fills the display");
}

static void testEdgeTab(void) {
    CHECK(ApolloDuoAccountShowsEdgeTab(2, YES, NO, NO), "tab on a section's own page");
    CHECK(!ApolloDuoAccountShowsEdgeTab(1, NO, NO, NO), "no tab on Overview");
    CHECK(!ApolloDuoAccountShowsEdgeTab(3, YES, NO, NO), "no tab on a nested page");
    CHECK(!ApolloDuoAccountShowsEdgeTab(2, NO, NO, NO), "no tab on a link opened from the profile");
    CHECK(!ApolloDuoAccountShowsEdgeTab(2, YES, YES, NO), "no tab under a modal");
    CHECK(!ApolloDuoAccountShowsEdgeTab(2, YES, NO, YES), "no tab during a transition");
}

static void testMemory(void) {
    ApolloDuoAccountSectionMemory *memory = [ApolloDuoAccountSectionMemory new];
    NSObject *posts = [NSObject new], *comments = [NSObject new];
    NSString *mine = ApolloDuoAccountSectionScope(@"Alice", @"alice");
    NSArray *offered = @[@"Posts", @"Comments", @"Saved"];
    [memory remember:posts title:@"Posts" scope:mine];
    [memory remember:comments title:@"Comments" scope:mine];
    CHECK([memory pageForTitle:@"Posts" scope:ApolloDuoAccountSectionScope(@"alice", @"ALICE") offered:offered] == posts,
          "the same account and profile, any case, get the page back");
    [memory remember:[NSObject new] title:@"Posts" scope:mine];
    CHECK(memory.count == 2, "one page per section");

    // Another profile under the same account forgets this one's pages.
    NSString *visit = ApolloDuoAccountSectionScope(@"alice", @"bob");
    CHECK([memory pageForTitle:@"Comments" scope:visit offered:offered] == nil, "another profile gets nothing");
    CHECK(memory.count == 0, "and the old profile's pages are dropped");

    // An account change on the same profile is a different scope too.
    [memory remember:posts title:@"Posts" scope:visit];
    CHECK([memory pageForTitle:@"Posts" scope:ApolloDuoAccountSectionScope(@"carol", @"bob") offered:offered] == nil,
          "an account switch forgets the pages");

    // A refresh that no longer offers a section drops its page.
    [memory remember:posts title:@"Posts" scope:mine];
    [memory remember:comments title:@"Comments" scope:mine];
    CHECK([memory pageForTitle:@"Comments" scope:mine offered:@[@"Posts"]] == nil, "a section no longer offered is gone");
    CHECK(memory.count == 1, "only the offered section's page stays");
    [memory forgetAll];
    CHECK(memory.count == 0 && memory.scope == nil, "forgetAll clears everything");
}

static void testDrags(void) {
    const CGFloat travel = 260;
    CHECK(ApolloDuoPanelDragProgress(0, 130, travel) == 0.5, "half the travel is half open");
    CHECK(ApolloDuoPanelDragProgress(0, -40, travel) == 0, "dragging outward from the tab stays closed");
    CHECK(ApolloDuoPanelDragProgress(1, 80, travel) == 1, "never past open");
    CHECK(ApolloDuoPanelDragProgress(1, -130, travel) == 0.5, "closing from open");
    CHECK(ApolloDuoPanelDragProgress(0.3, 0, 0) == 0, "no travel snaps to the nearer end");

    CHECK(ApolloDuoPanelDragEndsOpen(NO, 0.4, 0, travel, NO), "opening past 35% completes");
    CHECK(!ApolloDuoPanelDragEndsOpen(NO, 0.2, 0, travel, NO), "a short drag springs back to the tab");
    CHECK(ApolloDuoPanelDragEndsOpen(NO, 0.05, 900, travel, NO), "an inward flick opens");
    CHECK(!ApolloDuoPanelDragEndsOpen(NO, 0.9, -400, travel, NO), "a flick back reverses an opening drag");
    CHECK(!ApolloDuoPanelDragEndsOpen(NO, 0.9, 0, travel, YES), "a cancelled opening drag goes back to the tab");
    CHECK(ApolloDuoPanelDragEndsOpen(YES, 0.1, 0, travel, YES), "a cancelled closing drag stays open");
    CHECK(!ApolloDuoPanelDragEndsOpen(YES, 0.6, 0, travel, NO), "closing past 35% dismisses");
    CHECK(ApolloDuoPanelDragEndsOpen(YES, 0.8, 0, travel, NO), "a small closing drag stays open");
    CHECK(!ApolloDuoPanelDragEndsOpen(YES, 0.95, -900, travel, NO), "an outward flick dismisses");
    CHECK(ApolloDuoPanelDragEndsOpen(YES, 0.3, 400, travel, NO), "a flick back keeps it open");
}

static void testGeometry(void) {
    CGRect bounds = CGRectMake(0, 0, 951, 669);
    ApolloDuoAccountSidebarGeometry ltr = ApolloDuoAccountSidebarGeometryFor(bounds, 0, 0, 0, 0, NO, 52, 1);
    CHECK(CGRectGetMinX(ltr.tabVisible) == 0 && CGRectGetWidth(ltr.tabVisible) >= 44 && CGRectGetHeight(ltr.tabVisible) >= 44,
          "the tab meets the leading edge with a 44pt target");
    CHECK(CGRectGetMinX(ltr.tab) < 0 && CGRectGetMaxX(ltr.tab) == CGRectGetMaxX(ltr.tabVisible),
          "its shape runs past the edge so it sits flush");
    CHECK(fabs(CGRectGetMidY(ltr.tabVisible) - 669 * 0.45) < 1, "around mid-height");
    CHECK(CGRectGetMinX(ltr.panel) == 12 && CGRectGetMinY(ltr.panel) == 12 && CGRectGetMaxY(ltr.panel) == 657,
          "the panel floats 12pt inside the display");
    CHECK(CGRectGetWidth(ltr.panel) == 300, "300pt wide at the default text size");
    CHECK(ltr.panelRadius == 40 && ltr.tabRadius == 22, "panel follows the display corners");
    CHECK(ltr.reserve >= CGRectGetWidth(ltr.tabVisible), "the page reserves the tab's width");

    ApolloDuoAccountSidebarGeometry rtl = ApolloDuoAccountSidebarGeometryFor(bounds, 0, 0, 0, 0, YES, 52, 1);
    CHECK(CGRectGetMaxX(rtl.tabVisible) == 951 && CGRectGetMaxX(rtl.panel) == 939, "RTL mirrors to the right edge");
    CHECK(CGRectGetMaxX(rtl.tab) > 951, "and bleeds past it");

    ApolloDuoAccountSidebarGeometry safe = ApolloDuoAccountSidebarGeometryFor(bounds, 30, 44, 20, 0, NO, 0, 1);
    CHECK(CGRectGetMinX(safe.tabVisible) == 44, "the tab's target starts at the safe area");
    CHECK(CGRectEqualToRect(safe.tab, safe.tabVisible), "and floats there instead of running under it");

    // RTL beside the trailing rail: the rail's inset is on the leading side.
    ApolloDuoAccountSidebarGeometry rail = ApolloDuoAccountSidebarGeometryFor(bounds, 0, 0, 0, 84, YES, 52, 1);
    CHECK(CGRectGetMaxX(rail.tabVisible) == 951 - 84 && CGRectGetMaxX(rail.tab) == 951 - 84,
          "RTL beside the rail: the tab stays clear of it");
    CHECK(CGRectGetMaxX(rail.panel) == 951 - 84 - 12, "and so does the panel");
    CHECK(CGRectGetMinX(safe.panel) == 56 && CGRectGetMinY(safe.panel) == 36 && CGRectGetMaxY(safe.panel) == 643,
          "the panel keeps clear of the safe area");
    CHECK(safe.panelRadius == 28, "without display corners the panel uses 28pt");

    ApolloDuoAccountSidebarGeometry large = ApolloDuoAccountSidebarGeometryFor(bounds, 0, 0, 0, 0, NO, 52, 2);
    CHECK(CGRectGetWidth(large.panel) == 405, "larger text widens the panel, within a cap");
    ApolloDuoAccountSidebarGeometry narrow = ApolloDuoAccountSidebarGeometryFor(CGRectMake(0, 0, 320, 400), 0, 0, 0, 0, NO, 0, 1);
    CHECK(CGRectGetMaxX(narrow.panel) <= 320 - 12, "a narrow container never overflows");
}

int main(void) {
    @autoreleasepool {
        testGroups();
        testSelection();
        testStacks();
        testEdgeTab();
        testMemory();
        testDrags();
        testGeometry();
    }
    if (failures) {
        fprintf(stderr, "%d failure(s)\n", failures);
        return 1;
    }
    printf("duo account navigation tests passed\n");
    return 0;
}
