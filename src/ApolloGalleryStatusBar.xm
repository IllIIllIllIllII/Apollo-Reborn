// ApolloGalleryStatusBar.xm
//
// Hides the status bar while Gallery View's grid is on screen.
//
// UIKit asks the page at the end of the window's
// childViewControllerForStatusBarHidden chain. UINavigationController answers
// nil instead of its top page, and so do the open Duo's ApolloDuoSplitHost and
// its UISplitViewController, so the grid itself was never asked.
//
// With the status bar gone, the top of the open Duo's landscape rail is empty,
// so the grid's top bar runs over it to the screen's edge.

#import <UIKit/UIKit.h>

#import "ApolloCommon.h"
#import "ApolloGalleryViewController.h"

// The grid `page` shows: `page` itself, the top page of a navigation stack,
// or a grid inside an on-screen child of a container such as the Duo's split.
static UIViewController *ApolloGalleryGridShownBy(UIViewController *page) {
    if (!page) return nil;
    if ([page isKindOfClass:[ApolloGalleryViewController class]]) return page;
    if ([page isKindOfClass:[UINavigationController class]]) {
        return ApolloGalleryGridShownBy(((UINavigationController *)page).topViewController);
    }
    for (UIViewController *child in page.childViewControllers) {
        if (!child.viewIfLoaded.window) continue;
        UIViewController *grid = ApolloGalleryGridShownBy(child);
        if (grid) return grid;
    }
    return nil;
}

%hook _TtC6Apollo26ApolloNavigationController

- (UIViewController *)childViewControllerForStatusBarHidden {
    UINavigationController *navigation = (UINavigationController *)self;
    UIViewController *grid = ApolloGalleryGridShownBy(navigation.topViewController);
    // A grid on its way out keeps answering until the page lands.
    if (!grid) grid = ApolloGalleryGridShownBy([navigation.transitionCoordinator viewControllerForKey:UITransitionContextFromViewControllerKey]);
    return grid ?: %orig;
}

%end

// UINavigationBar keeps its items clear of the whole vertical rail, whatever
// its controllers' safe areas say, and adds no margin on that side. Gallery
// View's bar keeps only the screen's own inset there plus the 20pt UIKit
// leaves on the leading side, so its buttons sit over the rail's empty top
// and still hide with the title. The open Duo's rail is on the right either
// way it's turned; the cover's runs along its camera, inside the screen's own
// inset, so it keeps its place.
static const CGFloat kApolloGalleryBarEdgeGap = 20;
static UIEdgeInsets ApolloGalleryBarInsets(UINavigationBar *bar, CGRect frame, UIView *superview, UIEdgeInsets insets) {
    UIWindow *window = superview.window;
    if (!window) return insets;
    id navigation = bar.delegate;
    if (![navigation isKindOfClass:[UINavigationController class]]
        || ![((UINavigationController *)navigation).topViewController isKindOfClass:[ApolloGalleryViewController class]]) return insets;
    CGRect inWindow = [superview convertRect:frame toView:nil];
    if (CGRectGetMaxX(inWindow) < CGRectGetMaxX(window.bounds) - 0.5) return insets;
    insets.right = MIN(insets.right, window.safeAreaInsets.right + kApolloGalleryBarEdgeGap);
    return insets;
}

%group ApolloGalleryBarRail

%hook UINavigationBar

- (UIEdgeInsets)_safeAreaInsetsForFrame:(CGRect)frame inSuperview:(UIView *)superview ignoreViewController:(BOOL)ignoreViewController {
    return ApolloGalleryBarInsets(self, frame, superview, %orig);
}

%end

%end

%ctor {
    %init;
    ApolloLog(@"[GalleryStatusBar] status bar hook installed");
    // Only the Duo has the rail.
    if (ApolloDeviceIsDuo()
        && [UINavigationBar instancesRespondToSelector:@selector(_safeAreaInsetsForFrame:inSuperview:ignoreViewController:)]) {
        %init(ApolloGalleryBarRail);
        ApolloLog(@"[GalleryStatusBar] rail bar hook installed");
    }
}
