#import <UIKit/UIKit.h>

// Gradient background for custom themes (kApolloThemeGradientBackgroundKey).
//
// Lists whose background is the theme's page color get a fixed gradient behind
// their rows, from the page color at the top to the theme's end color at the
// bottom. Rows painted in the page or card color (posts, comments, settings
// rows, the gaps between posts) turn clear so it shows through. Bars, raised
// surfaces, and every other surface stay solid.

// The gradient, top to bottom, in the current appearance. Hidden while that
// appearance has none. Lists get one as their backgroundView; a list's own
// backdrop (a subreddit or profile banner) can host one under its artwork
// instead, and its rows clear the same way.
@interface ApolloThemeGradientView : UIView
- (void)refreshColors;
@end

__BEGIN_DECLS

// Adds, updates, or removes the gradient on every list in the app's windows,
// after a theme change. Main thread only.
void ApolloThemeGradientBackgroundRefresh(void);

// Re-syncs one list's gradient and its rows on screen. Main thread only.
void ApolloThemeGradientBackgroundSyncList(UIScrollView *list);

// YES when `cell` sits in a list showing the gradient, so code that paints
// rows in the card color should leave them clear.
BOOL ApolloThemeGradientShowsThroughCell(UIView *cell);

__END_DECLS
