// Pure rules behind the open Duo profile's full-screen sections and their
// sidebar (ApolloDuoSplitView.xm, ApolloDuoAccountSidebar.m). Foundation and
// CoreGraphics only, so tests/run_duo_account_navigation_tests.sh checks them
// on the host.
#pragma once

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
__BEGIN_DECLS

// The profile's sections, grouped for the sidebar: what you posted, what you
// kept or rated, who and what you follow, then moderation. Only titles the
// native menu offers appear, each once; Overview is the sidebar's View
// Profile, not a row. Another user's profile never lists your private lists.
NSArray<NSArray<NSString *> *> *ApolloDuoAccountPanelGroups(NSArray<NSString *> *offered, BOOL ownProfile);

// Whether a section is one only your own profile offers.
BOOL ApolloDuoAccountSectionIsPrivate(NSString *title);

typedef NS_ENUM(NSInteger, ApolloDuoAccountSelection) {
    // The section already showing, at its root: only the sidebar closes.
    ApolloDuoAccountSelectionDismiss = 0,
    // Back to the profile (View Profile).
    ApolloDuoAccountSelectionProfile,
    // A page of that section this profile visit already opened.
    ApolloDuoAccountSelectionReuse,
    // The native row opens it.
    ApolloDuoAccountSelectionOpen,
};

// `title` nil is View Profile. `current` is the section showing (nil on the
// profile); `atSectionRoot` is whether nothing is open above it.
ApolloDuoAccountSelection ApolloDuoAccountSelectionFor(NSString *_Nullable title, NSString *_Nullable current,
                                                       BOOL atSectionRoot, BOOL remembered);

// A section replaces whatever showed above the profile: the stack is the
// profile and that page, never one section on top of another, so Back from
// any section returns straight to the profile.
NSArray *ApolloDuoAccountStackForSection(id root, id _Nullable section);
// A link opened inside a page goes on top of it.
NSArray *ApolloDuoAccountStackForPush(NSArray *stack, id _Nullable page);
// One page fewer, never below the profile.
NSArray *ApolloDuoAccountStackForBack(NSArray *stack);

// Anything above the profile fills the display; the profile alone keeps its
// header and shortcut column.
BOOL ApolloDuoAccountShowsFullScreen(NSUInteger pageCount);
// The edge tab shows only on a section's own page, with nothing presented
// over it and no transition moving it.
BOOL ApolloDuoAccountShowsEdgeTab(NSUInteger pageCount, BOOL topIsSection, BOOL presenting, BOOL transitioning);

// Which signed-in account and which profile a remembered page belongs to.
NSString *ApolloDuoAccountSectionScope(NSString *_Nullable account, NSString *_Nullable profile);

// The pages of one profile visit, by section title. A page is only handed
// back for the scope it was kept for, and while its section is still offered;
// a different account or profile forgets them all.
@interface ApolloDuoAccountSectionMemory : NSObject
@property(nonatomic, copy, readonly, nullable) NSString *scope;
@property(nonatomic, readonly) NSUInteger count;
- (void)remember:(id)page title:(NSString *)title scope:(NSString *)scope;
- (nullable id)pageForTitle:(NSString *)title scope:(NSString *)scope offered:(NSArray<NSString *> *)offered;
// Drops pages whose sections are no longer offered, or all of them for
// another scope.
- (void)pruneForScope:(NSString *)scope offered:(NSArray<NSString *> *)offered;
- (void)forget:(NSString *)title;
- (void)forgetAll;
- (NSArray *)allPages;
@end

// How open the sidebar is, 0 (the tab) to 1 (the panel), `inward` points
// into a drag that began at `start`. Inward is toward the display's middle.
CGFloat ApolloDuoPanelDragProgress(CGFloat start, CGFloat inward, CGFloat travel);
// Where a released drag settles. A cancelled one goes back to where it began;
// otherwise it completes past 35% of the way or on a flick that way, and a
// flick back reverses it at any distance.
BOOL ApolloDuoPanelDragEndsOpen(BOOL startedOpen, CGFloat progress, CGFloat inwardVelocity, CGFloat travel,
                                BOOL cancelled);

typedef struct {
    // The tab and the panel, in the container's coordinates. At the display
    // edge the tab runs past it so its rounded shape meets the edge flush;
    // `tabVisible` is the part on screen. Inside a leading safe area (the
    // rail, in RTL) the two are the same and the tab floats.
    CGRect tab;
    CGRect tabVisible;
    CGRect panel;
    CGFloat tabRadius;
    CGFloat panelRadius;
    // What a section's page reserves on its leading side while the tab shows.
    CGFloat reserve;
} ApolloDuoAccountSidebarGeometry;

// `safe*` are the container's safe area insets; `rtl` mirrors everything.
// `textScale` (1 at the default size) widens the panel for larger text.
ApolloDuoAccountSidebarGeometry ApolloDuoAccountSidebarGeometryFor(CGRect bounds, CGFloat safeTop, CGFloat safeLeft,
                                                                   CGFloat safeBottom, CGFloat safeRight, BOOL rtl,
                                                                   CGFloat displayRadius, CGFloat textScale);

__END_DECLS
NS_ASSUME_NONNULL_END
