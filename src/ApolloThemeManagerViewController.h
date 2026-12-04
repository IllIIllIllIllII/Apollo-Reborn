#import <UIKit/UIKit.h>
#import "settings/ApolloSettingsTableViewController.h"

// ApolloThemeManagerViewController — the v2 Theme Manager UI (spec §13).
//
// Two roles in one class:
//   * list mode (default init): consolidated Themes hub.
//   * editor mode (initEditorForThemeID:): name, variant, light/dark colors,
//     advanced overrides, live preview, apply.
//
// Subclasses ApolloSettingsTableViewController so that — exactly like the
// Apollo Reborn settings screen — the list inherits the ambient Apollo theme
// (stock themes like Solarized/Outrun included) by sampling the presenting
// Appearance settings table, instead of rendering in the default grey/black.
// The editor draws in the theme it edits instead.
@interface ApolloThemeManagerViewController : ApolloSettingsTableViewController

- (instancetype)initEditorForThemeID:(NSString *)themeID;

// YES for the editor, which draws in the appearance its Light/Dark switch
// picks, so the status bar takes its style from it.
@property (nonatomic, readonly, getter=isEditor) BOOL editor;

@end

// Three overlapping circles (background, accent, text) that stand for a
// theme in Your Themes, the Theme Gallery and Apollo's theme picker.
FOUNDATION_EXPORT UIImage *ApolloThemePaletteDotsImage(UIColor *background, UIColor *accent, UIColor *label);
