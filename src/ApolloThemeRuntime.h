#import "ApolloThemeTokens.h"

// ApolloThemeRuntime — the runtime seam (spec §8–§12).
//
// Consumes a compiled token table and serves it to Apollo as cached *dynamic*
// UIColors via two clean seams:
//   1. donor-constant swap: Apollo's hardcoded outrun role constants (the
//      private runtime probe) are mapped to semantic tokens on the UIColor
//      constructor hot path;
//   2. semantic UIKit accessor override: +[UIColor secondarySystemBackground...]
//      etc. return the corresponding token.
// Both return cached dynamic colours so light/dark resolves natively with no
// currentTraitCollection guessing and no per-frame allocation.
//
// The runtime is deliberately small and deterministic: it knows nothing about
// prompts, editor state, or variant generation — only the compiled light/dark
// token table the Store + Compiler hand it, plus a recovered table of the
// stock Apollo themes' accents (served through ApolloThemeAccentColor for
// tweak-drawn UI when no custom theme is active).

__BEGIN_DECLS

// YES while a custom theme is active and the table is compiled.
BOOL ApolloThemeRuntimeIsActive(void);

// Native adaptive label color for Liquid Glass navigation chrome, independent
// of the custom theme's content palette.
UIColor *ApolloNavigationChromeColor(void);

// Shared moderator identity color for native Apollo surfaces and tweak menus.
UIColor *ApolloModeratorColor(void);

// Cached dynamic colour for a token, or nil if inactive / out of range.
UIColor *ApolloThemeRuntimeColor(ApolloThemeToken token);

// The EFFECTIVE accent for tweak-drawn UI: the custom theme's accent when one
// is active, else the stock Apollo theme's (from a table recovered from the
// binary's accent switch). nil only if neither can be determined — callers
// supply their own last-resort (typically a view tint or systemBlue).
UIColor *ApolloThemeAccentColor(void);

// The accent for Liquid Glass bar chrome (selected tab, accented bar buttons).
// Clear for stock Chumbus, whose accent is its bar color so the selected tab
// and the bar buttons vanish; a glass pill would otherwise show them.
UIColor *ApolloThemeBarAccentColor(void);

// Independent press feedback: automatic custom tint, or Apollo's
// original light/dark row highlight for stock themes.
UIColor *ApolloThemeRowHighlightColor(void);

// The EFFECTIVE card/cell background for tweak-drawn UI: the custom theme's
// card color when one is active, else the stock theme's (Pure Black Dark
// Mode aware). nil only if neither can be determined — callers supply their
// own last-resort (typically secondarySystemGroupedBackgroundColor).
UIColor *ApolloThemeCardBackgroundColor(void);

// The EFFECTIVE page background for tweak-drawn UI: the custom theme's page
// color when one is active, else the stock theme's (Pure Black Dark Mode
// aware). nil only if neither can be determined — callers supply their own
// last-resort (typically systemGroupedBackgroundColor).
UIColor *ApolloThemePageBackgroundColor(void);

// The EFFECTIVE separator color for tweak-drawn UI: the custom theme's
// separator when one is active, else the stock theme's (Pure Black Dark
// Mode aware). nil only if neither can be determined — callers supply their
// own last-resort (typically UIColor.separatorColor).
UIColor *ApolloThemeSeparatorColor(void);

// Page background, accent and primary text of a stock theme for one
// appearance, by AppColorTheme value or display name ("fieryStare" or
// "Fiery Stare"). NO for a name that isn't a stock theme.
BOOL ApolloThemeStockPalette(NSString *name, BOOL dark, UIColor **outBackground,
                             UIColor **outAccent, UIColor **outLabel);

// A stock theme as a custom-theme input (light and dark, every Advanced
// color set, Pure Black aware), for previewing it and for Copy & Edit. nil
// for a name that isn't a stock theme. Compile it with advanced options on.
NSDictionary *ApolloThemeStockThemeInput(NSString *name);

// YES when `name` (AppColorTheme value or display name) is the stock theme
// on screen: custom themes are off and Apollo has it selected.
BOOL ApolloThemeIsActiveStockTheme(NSString *name);

// Subreddit list surfaces and text, including custom themes and both Pure Black modes.
UIColor *ApolloThemeSubredditListBackgroundColor(void);
UIColor *ApolloThemeSubredditListHeaderBackgroundColor(void);
UIColor *ApolloThemeSubredditListTextColor(void);
UIColor *ApolloThemeSubredditListSecondaryTextColor(void);

// Native settings text colors, including custom themes and Pure Black.
UIColor *ApolloThemeSettingsTextColor(void);
UIColor *ApolloThemeSettingsSecondaryTextColor(void);

// Gradient background. Enabled: either appearance's theme has it on. Colors:
// the page color and the end color for `traits`' appearance; NO when that
// appearance has no gradient. IsPageColor / IsCardColor: `color` is the
// theme's page or card color (either appearance), opaque.
BOOL ApolloThemeRuntimeGradientEnabled(void);
BOOL ApolloThemeRuntimeGradientColors(UITraitCollection *traits, UIColor **outTop, UIColor **outBottom);
BOOL ApolloThemeRuntimeIsPageColor(UIColor *color, UITraitCollection *traits);
BOOL ApolloThemeRuntimeIsCardColor(UIColor *color, UITraitCollection *traits);

// Recover the accent wash Apollo flattens onto a new comment's background.
UIColor *ApolloThemeRuntimeTranslucentAccentMix(UIColor *color, UITraitCollection *traits);

// Correct a RESOLVED color that was derived from a theme token under the wrong
// appearance (ambient resolution vs the themed window — see issue #810):
// returns the matching token's value for `traits`' light/dark mode, or nil
// when the color is not a theme token value / needs no correction.
UIColor *ApolloThemeRuntimeReresolveColor(UIColor *color, UITraitCollection *traits);

// Re-derive a caller-provided system font in the active theme's system design.
// Returns `base` unchanged when the theme runtime is inactive or the active
// theme uses the default system font.
UIFont *ApolloThemeRuntimeFont(UIFont *base);

// Mark a text control whose font the tweak sets DELIBERATELY in a specific
// design (the theme editor's font-picker tiles and preview rows): the font
// sink hooks and the live font-refresh walk leave pinned views untouched.
void ApolloThemeRuntimeSetFontPinned(id view, BOOL pinned);

// Keep a label's text color as set: for previews of a theme other than the
// active one, whose colors can match the stock palette the runtime remaps.
void ApolloThemeRuntimeSetTextColorPinned(id view, BOOL pinned);

// Preserve a tweak-owned visual-effect fill on Apollo's custom search field.
void ApolloThemeRuntimeSetBackgroundColorPassthrough(id view, BOOL enabled);

// Walk the app's windows and re-derive system-design fonts on Apollo-owned
// labels / text fields / text views (plus vetted nav/tab-bar chrome) into the
// active theme's font — the live-update path after a font change. Also runs
// as part of ApolloThemeRuntimeInvalidate. Main thread only.
void ApolloThemeRuntimeRefreshFonts(void);

// Monotonic counter bumped whenever the compiled token table or the
// enabled/disabled state changes (reload/enable/disable). ApolloThemeRuntimeColor
// itself always allocates a fresh dynamic-provider colour (a shared/cached
// instance over-releases at certain UIKit cell-prep call sites — see the
// Runtime's implementation comment), so callers that want to skip redundant
// re-application of an unchanged colour (e.g. on every layoutSubviews pass)
// should cache this epoch alongside their own applied state instead of
// comparing UIColor pointers, which are never equal across calls.
uint64_t ApolloThemeRuntimeEpoch(void);

// Recompile from the Store's active theme and rebuild the runtime tables.
// Honours the enabled flag and the crash kill-switch. Call after any edit.
void ApolloThemeRuntimeReload(void);

// Enable: save the user's current Apollo theme, hijack the donor slot, compile,
// activate, and repaint — no relaunch needed (spec §8.2).
void ApolloThemeRuntimeEnable(void);
// Disable: restore the previously-selected Apollo theme and clear tables (§8.3).
void ApolloThemeRuntimeDisable(void);

// Repaint visible UI after activation/edit via Apollo's own theme-change
// notifications (plus the legacy window-style flip while the fallback is on).
void ApolloThemeRuntimeInvalidate(void);

// Legacy repaint fallback (window-style flip). Default ON for one release while
// the native-notification path is validated (spec §12.2).
BOOL ApolloThemeRuntimeUseLegacyRepaintFallback(void);
void ApolloThemeRuntimeSetLegacyRepaintFallback(BOOL on);

// Debug instrumentation (spec §17). Off by default.
void ApolloThemeRuntimeSetDebugLogging(BOOL on);
BOOL ApolloThemeRuntimeDebugLogging(void);

__END_DECLS
