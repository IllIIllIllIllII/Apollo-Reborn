// ApolloGalleryStatusBar.xm
//
// Hides the status bar while Gallery View's grid is on screen.
//
// UIKit asks the page at the end of the window's
// childViewControllerForStatusBarHidden chain. UINavigationController answers
// nil instead of its top page, and so do the open Duo's ApolloDuoSplitHost and
// its UISplitViewController, so the grid itself was never asked.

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
    return ApolloGalleryGridShownBy(((UINavigationController *)self).topViewController) ?: %orig;
}

%end

%ctor {
    %init;
    ApolloLog(@"[GalleryStatusBar] status bar hook installed");
}
