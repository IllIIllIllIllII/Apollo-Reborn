#import <UIKit/UIKit.h>

// Gradient background for custom themes (kApolloThemeGradientBackgroundKey).
//
// Lists whose background is the theme's page color get a fixed gradient behind
// their rows, from the page color at the top to the theme's end color at the
// bottom. Texture rows painted in the page color (the gaps between posts) turn
// clear so it shows through. Cards, bars, and every other surface stay solid.

__BEGIN_DECLS

// Adds, updates, or removes the gradient on every list in the app's windows,
// after a theme change. Main thread only.
void ApolloThemeGradientBackgroundRefresh(void);

__END_DECLS
