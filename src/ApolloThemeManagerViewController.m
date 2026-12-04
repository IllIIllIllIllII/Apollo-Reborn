#import "ApolloThemeManagerViewController.h"
#import "ApolloThemeTokens.h"
#import "ApolloThemeStore.h"
#import "ApolloThemeCompiler.h"
#import "ApolloThemeRuntime.h"
#import "ApolloThemeAI.h"
#import "ApolloThemeAISheets.h"
#import "ApolloThemeAIOverlay.h"
#import "ApolloThemeGalleryCatalog.h"
#import "ApolloThemeGalleryViewController.h"
#import "ApolloThemeShareImage.h"
#import "ApolloThemeQRScanViewController.h"
#import "ApolloCommon.h"
#import "ApolloState.h"
#import "ApolloTabBarStyle.h"
#import "ApolloNavigationActions.h"
#import "settings/ApolloSettingsPinnedPreview.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PhotosUI/PhotosUI.h>
#import <LinkPresentation/LinkPresentation.h>

// ---------------------------------------------------------------------------
// Share-sheet item for the theme card
// ---------------------------------------------------------------------------

// A bare UIImage activity item gives the share sheet no preview metadata, so
// its header shows the generic white app-icon-grid placeholder. Wrap the card
// so the header shows the card itself + the theme name; the underlying item is
// still the plain UIImage, so Save Image / Messages / Mail behave unchanged.
@interface ApolloThemeCardActivityItem : NSObject <UIActivityItemSource>
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, copy) NSString *title;
@end

@implementation ApolloThemeCardActivityItem
- (id)activityViewControllerPlaceholderItem:(UIActivityViewController *)controller { return self.image; }
- (id)activityViewController:(UIActivityViewController *)controller itemForActivityType:(UIActivityType)type { return self.image; }
- (NSString *)activityViewController:(UIActivityViewController *)controller subjectForActivityType:(UIActivityType)type { return self.title ?: @""; }
- (LPLinkMetadata *)activityViewControllerLinkMetadata:(UIActivityViewController *)controller {
    LPLinkMetadata *metadata = [[LPLinkMetadata alloc] init];
    metadata.title = self.title;
    if (self.image) {
        metadata.imageProvider = [[NSItemProvider alloc] initWithObject:self.image];
        metadata.iconProvider = [[NSItemProvider alloc] initWithObject:self.image];
    }
    return metadata;
}
@end

extern BOOL ApolloThemeOpenNativeThemePickerFromHub(UIViewController *hub);
extern UIMenu *ApolloThemeCommentsThemeMenu(UIViewController *host, void (^didPick)(void));
extern UITableViewCell *ApolloThemeAppAppearanceCell(UIViewController *host, UIColor *textColor,
                                                     UIColor *secondaryColor, void (^didChange)(void));
extern BOOL ApolloThemeQuickSwitchAvailable(void);
extern BOOL ApolloThemeQuickSwitchEnabled(void);
extern void ApolloThemeSetQuickSwitchEnabled(BOOL enabled);
extern NSArray<NSDictionary *> *ApolloThemeDarkModeOptions(void);
extern void ApolloThemeSetDarkModeOption(NSString *title, BOOL on);

static NSString * const kApolloThemeManagerMigrationNoteShownKey = @"ApolloThemeManagerMigrationNoteShown.v1";

// Symbols for Apollo's Dark Mode rows, matched on its titles.
static NSString *DarkModeOptionSymbol(NSString *title) {
    if ([title rangeOfString:@"PURER"].location != NSNotFound) return @"moon.stars.fill";
    if ([title rangeOfString:@"Smear" options:NSCaseInsensitiveSearch].location != NSNotFound) return @"scribble.variable";
    return @"moon.fill";
}

// ---------------------------------------------------------------------------
// Small swatch helper
// ---------------------------------------------------------------------------

static UIImage *SwatchImage(UIColor *color, CGFloat side) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, side - 1, side - 1) cornerRadius:6];
        [(color ?: UIColor.tertiarySystemFillColor) setFill];
        [p fill];
        [[UIColor.separatorColor colorWithAlphaComponent:0.5] setStroke];
        p.lineWidth = 1;
        [p stroke];
    }];
}

// Top-to-bottom swatch for the gradient color row.
static UIImage *GradientSwatchImage(UIColor *top, UIColor *bottom, CGFloat side) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, side - 1, side - 1) cornerRadius:6];
        CGContextSaveGState(ctx.CGContext);
        [p addClip];
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)top.CGColor, (id)bottom.CGColor], NULL);
        CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointMake(0, 0), CGPointMake(0, side), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
        CGContextRestoreGState(ctx.CGContext);
        [[UIColor.separatorColor colorWithAlphaComponent:0.5] setStroke];
        p.lineWidth = 1;
        [p stroke];
    }];
}

// pickingInputKey while the color picker edits the gradient end color, which
// is stored outside the theme's input colors.
static NSString * const kGradientEndPickKey = @"gradientEnd";

// Apollo's app-group defaults, opened once: a fresh suite per lookup cost
// milliseconds on every row that showed an Apollo theme name.
static NSUserDefaults *ApolloGroupSuite(void) {
    static NSUserDefaults *suite;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ suite = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.christianselig.apollo"]; });
    return suite;
}

static ApolloThemeMode CurrentAppearanceMode(UITraitCollection *traits) {
    return traits.userInterfaceStyle == UIUserInterfaceStyleDark
        ? ApolloThemeModeDark : ApolloThemeModeLight;
}

static UIImage *ThemeAssignmentImage(NSString *symbolName) {
    NSString *bundlePath = ApolloBundledResourcePath(@"ApolloThemeSymbols", @"bundle");
    NSBundle *symbols = bundlePath ? [NSBundle bundleWithPath:bundlePath] : nil;
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular];
    UIImage *image = symbols
        ? [UIImage imageNamed:symbolName inBundle:symbols compatibleWithTraitCollection:nil]
        : nil;
    return [(image ?: [UIImage systemImageNamed:@"checkmark" withConfiguration:config])
        imageByApplyingSymbolConfiguration:config];
}

static UIImageView *ThemeModeIndicator(NSString *symbolName, UIColor *tint) {
    CGFloat pointSize = [symbolName isEqualToString:@"moon.fill"] ? 10.5 : 17.0;
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:pointSize
                                                        weight:UIImageSymbolWeightRegular];
    UIImage *image = [symbolName hasPrefix:@"custom."]
        ? ThemeAssignmentImage(symbolName)
        : [UIImage systemImageNamed:symbolName withConfiguration:config];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = tint;
    view.contentMode = UIViewContentModeScaleAspectFit;
    [view.widthAnchor constraintEqualToConstant:[symbolName hasPrefix:@"custom."] ? 32.0 : 24.0].active = YES;
    [view.heightAnchor constraintEqualToConstant:32.0].active = YES;
    return view;
}

static NSString *ThemeInputDescription(NSString *key) {
    if ([key isEqualToString:kApolloThemeInputAccent])
        return @"Selected tabs, links, switches, buttons, and active controls.";
    if ([key isEqualToString:kApolloThemeInputBackground])
        return @"Main page background behind cards and grouped sections.";
    if ([key isEqualToString:kApolloThemeInputCard])
        return @"List rows, setting cells, post cards, and grouped panels.";
    if ([key isEqualToString:kApolloThemeInputRaised])
        return @"Raised surfaces such as inset controls and elevated panels.";
    if ([key isEqualToString:kApolloThemeInputBars])
        return @"Navigation bars, tab bar backing, and other app chrome.";
    if ([key isEqualToString:kApolloThemeInputText])
        return @"Primary text. Auto keeps contrast readable against the background.";
    if ([key isEqualToString:kApolloThemeInputMutedText])
        return @"Secondary labels, metadata, placeholders, and disabled text.";
    if ([key isEqualToString:kApolloThemeInputSeparator])
        return @"Thin divider lines between rows, cells, and grouped sections.";
    return nil;
}

// The systemFontOfSize: base may come back already themed (the runtime's
// UIFont factory hooks treat the tweak as Apollo code) — harmless, since
// ApolloThemeFontApply rebuilds from a pristine descriptor either way.
static UIFont *ThemeFontPreviewFont(ApolloThemeFont font, CGFloat size, UIFontWeight weight) {
    return ApolloThemeFontApply(font, [UIFont systemFontOfSize:size weight:weight]);
}

// ---------------------------------------------------------------------------

@interface ApolloThemeFontTile : UIControl
@property (nonatomic, strong) UILabel *sampleLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIImageView *checkView;
- (void)configureFont:(ApolloThemeFont)font
             selected:(BOOL)selected
                label:(UIColor *)label
            secondary:(UIColor *)secondary
               accent:(UIColor *)accent
                 fill:(UIColor *)fill;
@end

@implementation ApolloThemeFontTile

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.layer.cornerRadius = 8.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.0;
        self.translatesAutoresizingMaskIntoConstraints = NO;

        _sampleLabel = [[UILabel alloc] init];
        _sampleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _sampleLabel.text = @"Aa";
        _sampleLabel.adjustsFontSizeToFitWidth = YES;
        _sampleLabel.minimumScaleFactor = 0.75;

        // Each tile renders ITS OWN design — without the pin, the runtime's
        // UILabel setFont: sink hook rewrites every tile into the active
        // theme's design (all four tiles showed the selected font).
        ApolloThemeRuntimeSetFontPinned(_sampleLabel, YES);

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _nameLabel.adjustsFontSizeToFitWidth = YES;
        _nameLabel.minimumScaleFactor = 0.75;
        ApolloThemeRuntimeSetFontPinned(_nameLabel, YES);

        _detailLabel = [[UILabel alloc] init];
        _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _detailLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        _detailLabel.adjustsFontSizeToFitWidth = YES;
        _detailLabel.minimumScaleFactor = 0.75;
        ApolloThemeRuntimeSetFontPinned(_detailLabel, YES);

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
        _checkView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:cfg]];
        _checkView.translatesAutoresizingMaskIntoConstraints = NO;

        [self addSubview:_sampleLabel];
        [self addSubview:_nameLabel];
        [self addSubview:_detailLabel];
        [self addSubview:_checkView];

        [NSLayoutConstraint activateConstraints:@[
            [_sampleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
            [_sampleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:8.0],
            [_sampleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_checkView.leadingAnchor constant:-6.0],

            [_checkView.topAnchor constraintEqualToAnchor:self.topAnchor constant:8.0],
            [_checkView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8.0],
            [_checkView.widthAnchor constraintEqualToConstant:16.0],
            [_checkView.heightAnchor constraintEqualToConstant:16.0],

            [_nameLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
            [_nameLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10.0],
            [_nameLabel.topAnchor constraintEqualToAnchor:_sampleLabel.bottomAnchor constant:4.0],

            [_detailLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10.0],
            [_detailLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10.0],
            [_detailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:1.0],
            [_detailLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-8.0],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:72.0],
        ]];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}

- (void)configureFont:(ApolloThemeFont)font
             selected:(BOOL)selected
                label:(UIColor *)label
            secondary:(UIColor *)secondary
               accent:(UIColor *)accent
                 fill:(UIColor *)fill {
    self.tag = (NSInteger)font;
    self.backgroundColor = fill ?: UIColor.secondarySystemGroupedBackgroundColor;
    self.layer.borderColor = (selected ? (accent ?: UIColor.systemBlueColor) : [UIColor.separatorColor colorWithAlphaComponent:0.45]).CGColor;
    self.layer.borderWidth = selected ? 1.25 : 1.0;

    UIColor *primary = label ?: UIColor.labelColor;
    UIColor *muted = secondary ?: UIColor.secondaryLabelColor;
    UIColor *active = accent ?: UIColor.systemBlueColor;

    self.sampleLabel.textColor = selected ? active : primary;
    self.sampleLabel.font = ThemeFontPreviewFont(font, 25.0, UIFontWeightBold);
    self.nameLabel.text = ApolloThemeFontDisplayName(font);
    self.nameLabel.textColor = primary;
    self.nameLabel.font = ThemeFontPreviewFont(font, 13.0, UIFontWeightSemibold);
    self.detailLabel.text = ApolloThemeFontDetailName(font);
    self.detailLabel.textColor = muted;
    self.detailLabel.font = ThemeFontPreviewFont(font, 11.0, UIFontWeightRegular);
    self.checkView.hidden = !selected;
    self.checkView.tintColor = active;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", self.nameLabel.text, self.detailLabel.text];
    self.accessibilityTraits = selected ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
}

@end

typedef void (^ApolloThemeFontSelectionHandler)(ApolloThemeFont font);

@interface ApolloThemeFontGridCell : UITableViewCell
@property (nonatomic, copy) ApolloThemeFontSelectionHandler selectionHandler;
@property (nonatomic, strong) NSArray<ApolloThemeFontTile *> *tiles;
- (void)configureCurrent:(ApolloThemeFont)current
                   label:(UIColor *)label
               secondary:(UIColor *)secondary
                  accent:(UIColor *)accent
                    fill:(UIColor *)fill;
@end

@implementation ApolloThemeFontGridCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.preservesSuperviewLayoutMargins = YES;

        NSMutableArray *tiles = [NSMutableArray arrayWithCapacity:ApolloThemeFontCount];
        for (NSUInteger i = 0; i < ApolloThemeFontCount; i++) {
            ApolloThemeFontTile *tile = [[ApolloThemeFontTile alloc] init];
            tile.tag = (NSInteger)i;
            [tile addTarget:self action:@selector(tileTapped:) forControlEvents:UIControlEventTouchUpInside];
            [tiles addObject:tile];
        }
        _tiles = [tiles copy];

        UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[_tiles[0], _tiles[1]]];
        row1.axis = UILayoutConstraintAxisHorizontal;
        row1.spacing = 10.0;
        row1.distribution = UIStackViewDistributionFillEqually;

        UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[_tiles[2], _tiles[3]]];
        row2.axis = UILayoutConstraintAxisHorizontal;
        row2.spacing = 10.0;
        row2.distribution = UIStackViewDistributionFillEqually;

        UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:@[row1, row2]];
        grid.translatesAutoresizingMaskIntoConstraints = NO;
        grid.axis = UILayoutConstraintAxisVertical;
        grid.spacing = 8.0;
        grid.distribution = UIStackViewDistributionFillEqually;
        [self.contentView addSubview:grid];

        [NSLayoutConstraint activateConstraints:@[
            [grid.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [grid.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [grid.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8.0],
            [grid.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-8.0],
        ]];
    }
    return self;
}

- (void)tileTapped:(ApolloThemeFontTile *)tile {
    if (self.selectionHandler) self.selectionHandler((ApolloThemeFont)tile.tag);
}

- (void)configureCurrent:(ApolloThemeFont)current
                   label:(UIColor *)label
               secondary:(UIColor *)secondary
                  accent:(UIColor *)accent
                    fill:(UIColor *)fill {
    for (ApolloThemeFontTile *tile in self.tiles) {
        ApolloThemeFont font = (ApolloThemeFont)tile.tag;
        [tile configureFont:font
                   selected:(font == current)
                      label:label
                  secondary:secondary
                     accent:accent
                       fill:fill];
    }
}

@end

// ---------------------------------------------------------------------------

@interface ApolloThemeManagerViewController () <UIColorPickerViewControllerDelegate, UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *editingThemeID;     // nil = list mode
@property (nonatomic, assign) ApolloThemeMode editingMode; // which appearance the editor shows
@property (nonatomic, copy) NSString *pickingInputKey;     // input key currently in the colour picker
@property (nonatomic, strong) ApolloCompiledTheme *previewCompiled; // cached for editor preview
// Compile results for list swatches / fallback tinting, keyed on
// id|updatedAt|variant|advanced — recompiling per cell per layout pass is the
// hottest thing this screen does.
@property (nonatomic, strong) NSMutableDictionary<NSString *, ApolloCompiledTheme *> *compileCache;
// List mode: the appearance the preview shows and, with separate light/dark
// themes on, the slot a theme tap applies to.
@property (nonatomic, assign) ApolloThemeMode previewMode;
// Set once the user picks an appearance here; previewMode then stops
// following the window's style.
@property (nonatomic, assign) BOOL previewModeChosen;
// Drag-to-reorder of Your Themes, built like the account switcher's: the
// lifted row (wrapper = shadow, background fill, snapshot), its
// live order and slot, and the press that drives it.
@property (nonatomic, strong) UILongPressGestureRecognizer *reorderGesture;
@property (nonatomic, strong) UIView *reorderWrapper;
@property (nonatomic, strong) UIView *reorderBackground;
@property (nonatomic, strong) UIView *reorderSnapshot;
@property (nonatomic, copy) NSArray<NSDictionary *> *reorderThemes;
@property (nonatomic, strong) NSIndexPath *reorderHiddenPath;
@property (nonatomic, assign) NSInteger reorderSection;
@property (nonatomic, assign) NSInteger reorderOriginalRow;
@property (nonatomic, assign) NSInteger reorderCurrentRow;
@property (nonatomic, assign) CGFloat reorderTouchOffsetY;
@property (nonatomic, assign) CGRect reorderCardFrame;
@property (nonatomic, assign) CGFloat reorderCornerRadius;
@property (nonatomic, assign) CGPoint reorderLatestPoint; // table content coordinates
@property (nonatomic, assign) BOOL reorderActive;
@property (nonatomic, assign) BOOL reorderTransitioning;
@property (nonatomic, assign) BOOL reorderFinishPending;
@property (nonatomic, assign) BOOL reorderFinishCancelled;
@property (nonatomic, assign) BOOL reorderTouchInZone;
@property (nonatomic, strong) UISelectionFeedbackGenerator *reorderFeedback;
@property (nonatomic, strong) CADisplayLink *reorderAutoscroll;
// List rows by kind path, built once per table reload (rows aren't reused, and
// rebuilding the cards, preview and switch rows on every scroll stuttered).
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, UITableViewCell *> *listCellCache;
// Exact heights the table runs on while a row is lifted (see
// freezeTableGeometryForSection:anchor:): theme rows by id, everything else by
// index path, and the estimates to restore afterwards.
@property (nonatomic, copy) NSDictionary<NSIndexPath *, NSNumber *> *frozenHeights;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *frozenThemeRowHeights;
@property (nonatomic) NSInteger frozenThemeSection;
@property (nonatomic, assign) UIEdgeInsets savedHeightEstimates; // row, header, footer
// Apollo's Dark Mode rows (title, on), read when the page appears.
@property (nonatomic, copy) NSArray<NSDictionary *> *darkModeOptions;
// One view, so a Quick Switch change can fill or clear it in place.
@property (nonatomic, strong) UIView *appearanceFooter;
@end

// List mode:   Current (slot cards) | Separate switch | Preview | Themes | Browse | Appearance | Options
// Editor mode: 0 Name | 1 Variant+Mode | 2 Colours | 3 Advanced | 4 Font
//              5 Generate | 6 Preview | 7 Share | 8 Apply | 9 Delete
//              5 Generate | 6 Preview | 7 Apply | 8 Delete
enum { HSCurrent, HSSeparate, HSPreview, HSMyThemes, HSBrowse, HSAppearance, HSOptions, HSCount };
// The navigation-button row exists only on Liquid Glass, where buttons are
// neutral. Apollo's Dark Mode rows follow the last of these.
enum { HSOptionsCommentsTheme, HSOptionsTabIconTint, HSOptionsNavButtonAccent };
enum { ESName, ESVariant, ESColors, ESAdvanced, ESFont, ESGenerate, ESPreview, ESShare, ESApply, ESDelete, ESCount };

@implementation ApolloThemeManagerViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (instancetype)initEditorForThemeID:(NSString *)themeID {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _editingThemeID = [themeID copy];
        // Provisional only — viewDidLoad re-reads OUR trait collection, which
        // reflects any window-level appearance override (Apollo's own theme
        // system / the runtime); the raw screen traits can disagree with what
        // the user is actually looking at.
        _editingMode = CurrentAppearanceMode(self.traitCollection);
    }
    return self;
}

- (ApolloThemeStore *)store { return [ApolloThemeStore shared]; }

- (ApolloCompiledTheme *)compiledForTheme:(NSDictionary *)theme {
    if (![theme[@"input"] isKindOfClass:[NSDictionary class]]) return nil;
    if (!self.compileCache) self.compileCache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%d",
                     theme[@"id"], theme[@"updatedAt"], theme[@"variant"],
                     [theme[kApolloThemeAdvancedOptionsEnabledKey] boolValue]];
    ApolloCompiledTheme *compiled = self.compileCache[key];
    if (!compiled) {
        compiled = [ApolloCompiledTheme compiledThemeWithInput:theme[@"input"]
                                                       variant:ApolloThemeVariantFromKey(theme[@"variant"])
                                               advancedEnabled:[theme[kApolloThemeAdvancedOptionsEnabledKey] boolValue]];
        if (self.compileCache.count > 64) [self.compileCache removeAllObjects]; // stale-edit bound
        self.compileCache[key] = compiled;
    }
    return compiled;
}

- (UIColor *)themeColorForToken:(ApolloThemeToken)token fallback:(UIColor *)fallback {
    UIColor *runtimeColor = ApolloThemeRuntimeColor(token);
    if (runtimeColor) return runtimeColor;

    ApolloThemeStore *store = [self store];
    NSDictionary *active = store.customThemeEnabled ? [store activeTheme] : nil;
    ApolloCompiledTheme *compiled = active ? [self compiledForTheme:active] : nil;
    if (compiled) {
        return ApolloThemeUIColorFromRGB([compiled rgbForToken:token mode:CurrentAppearanceMode(self.traitCollection)]);
    }

    // No Apollo-Reborn custom theme active. Prefer the canonical stock-theme
    // helpers before sampling the previous navigation controller. In the iPad
    // pane layout Theme Manager is the ROOT of the detail stack, so its
    // predecessor is the blank detail placeholder rather than Appearance's
    // table; source-only inheritance therefore fell through to UIKit's dark
    // systemGroupedBackgroundColor (pure black) while the cards correctly used
    // Apollo's dark grey. The helpers work regardless of which column owns the
    // controller. Keep the source lookup as a fallback for an unknown/future
    // stock theme.
    switch (token) {
        case ApolloThemeTokenBackground: {
            UIColor *effective = ApolloThemePageBackgroundColor();
            if (effective) return effective;
            // A subreddit/post table can be clear over an immersive backdrop.
            // Use the same opaque surface as other pushed settings screens so
            // its content cannot show through this page during navigation.
            return ApolloInheritedSettingsBackgroundColor(self);
        }
        case ApolloThemeTokenSecondaryBackground:
        case ApolloThemeTokenTertiaryBackground:
        case ApolloThemeTokenElevatedBackground: {
            UIColor *effective = ApolloThemeCardBackgroundColor();
            if (effective) return effective;
            return [self apollo_themeCellBackgroundColor];
        }
        case ApolloThemeTokenSeparator:
        case ApolloThemeTokenOpaqueSeparator: {
            UIColor *effective = ApolloThemeSeparatorColor();
            if (effective) return effective;
            UITableView *source = ApolloInheritedSettingsThemeSourceTableView(self);
            return source.separatorColor ?: fallback;
        }
        case ApolloThemeTokenAccent:
        case ApolloThemeTokenLink:
            return [self apollo_themeAccentColor];
        default:
            return fallback;
    }
}

// Base-class hook (ApolloSettingsTableViewController) — redirect to our own
// tinting so we keep sole control over per-cell theming in willDisplayCell:,
// including the editor's live-preview swatch cells the base loop would clobber.
- (void)apollo_applyTheme {
    [self applyThemeTint];
}

- (UIColor *)themeAccentColor {
    return [self themeColorForToken:ApolloThemeTokenAccent
                           fallback:self.navigationController.view.tintColor ?: UIColor.systemBlueColor];
}

// Every stored theme (created, generated, imported) in one list, in the
// user's order: pinning the active theme first made rows jump under the
// user's finger on every selection. The source shows as a glyph per row.
- (NSArray<NSDictionary *> *)myThemes {
    // A drag shows its live order; the store gets the move on release.
    return self.reorderThemes ?: [[self store] allThemes];
}

// "majesticPurple" -> "Majestic Purple". AppColorTheme's raw keys are
// camelCase, not underscore_separated, so stringByReplacingOccurrencesOfString
// @"_" was always a no-op here — capitalizedString then only uppercases the
// first letter of the whole (space-less) run, e.g. "Majesticpurple".
static NSString *SpacedThemeName(NSString *raw) {
    if (!raw.length) return raw;
    static NSRegularExpression *boundary;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        boundary = [NSRegularExpression regularExpressionWithPattern:@"(?<=[a-z0-9])(?=[A-Z])" options:0 error:nil];
    });
    NSString *spaced = [boundary stringByReplacingMatchesInString:raw
                                                            options:0
                                                              range:NSMakeRange(0, raw.length)
                                                       withTemplate:@" "];
    spaced = [spaced stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    return spaced.capitalizedString ?: raw;
}

// The raw AppColorTheme key ("majesticPurple") while an Apollo theme is
// actually active, else nil. Shared by the display-name string and the
// stock-theme colour lookup below — both need the same donor-aware read.
- (NSString *)activeApolloThemeRawKey {
    if ([self store].activeSelectionKind != ApolloThemeSelectionApollo) return nil;
    NSString *raw = [[NSUserDefaults standardUserDefaults] stringForKey:@"AppColorTheme"];
    if (!raw.length) raw = [ApolloGroupSuite() stringForKey:@"AppColorTheme"];
    NSString *donor = [[self store] runtimeDonorTheme];
    if ([raw isEqualToString:donor]) raw = [self store].previousApolloTheme;
    return raw;
}

- (NSString *)apolloThemeDetail {
    if ([self store].activeSelectionKind != ApolloThemeSelectionApollo) return @"Not Active";
    NSString *raw = [self activeApolloThemeRawKey];
    if (!raw.length) return @"Default";
    return SpacedThemeName(raw);
}

// Only reports a value while an Apollo theme is what's actually active —
// echoing "Custom active" here read as a second, competing active indicator
// next to the gallery row's.
- (NSString *)apolloBrowseDetail {
    switch ([self store].activeSelectionKind) {
        case ApolloThemeSelectionGallery:
        case ApolloThemeSelectionCustom:
            return nil;
        case ApolloThemeSelectionApollo:
        default:
            return [self apolloThemeDetail];
    }
}

// Display-only read of Apollo's own comments-theme setting (same
// standard-then-group lookup Apollo uses for AppColorTheme).
- (NSString *)commentsThemeDetail {
    NSString *raw = [NSUserDefaults.standardUserDefaults stringForKey:@"CommentsColorTheme"];
    if (!raw.length) raw = [ApolloGroupSuite() stringForKey:@"CommentsColorTheme"];
    if (!raw.length) return @"Rainbow"; // Apollo's default
    return raw.capitalizedString;
}

static const NSInteger kPopUpChevronTag = 0x7EAF;

// Comments Theme opens Apollo's comments themes as a menu over the whole row.
- (void)attachCommentsThemeMenuToCell:(UITableViewCell *)cell {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = cell.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    __weak typeof(self) weakSelf = self;
    button.menu = ApolloThemeCommentsThemeMenu(self, ^{ [weakSelf refreshCommentsThemeRow]; });
    button.showsMenuAsPrimaryAction = YES;
    button.accessibilityLabel = cell.textLabel.text;
    button.accessibilityValue = cell.detailTextLabel.text;
    [cell addSubview:button];
    cell.isAccessibilityElement = NO;
    cell.accessibilityElements = @[button];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:13.0
                                                                                         weight:UIImageSymbolWeightSemibold];
    UIImageView *chevron = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:config]];
    chevron.tag = kPopUpChevronTag;
    cell.accessoryView = chevron;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
}

- (void)refreshCommentsThemeRow {
    UITableViewCell *cell = self.listCellCache[[NSIndexPath indexPathForRow:HSOptionsCommentsTheme inSection:HSOptions]];
    if (!cell) return;
    NSString *detail = [self commentsThemeDetail];
    cell.detailTextLabel.text = detail;
    ((UIView *)cell.accessibilityElements.firstObject).accessibilityValue = detail;
    [cell setNeedsLayout];
}

- (NSString *)galleryBrowseDetail {
    ApolloThemeStore *store = [self store];
    if (store.activeSelectionKind == ApolloThemeSelectionGallery) {
        NSDictionary *active = [store activeTheme];
        NSString *name = [active[@"name"] isKindOfClass:NSString.class] ? active[@"name"] : @"Gallery Theme";
        return [name stringByAppendingString:@" active"];
    }
    return nil;
}

- (NSString *)originDetailForTheme:(NSDictionary *)theme {
    NSString *origin = ApolloThemeOriginForTheme(theme);
    if ([origin isEqualToString:kApolloThemeOriginImported]) return @"Imported";
    if ([origin isEqualToString:kApolloThemeOriginGenerated]) return @"Generated";
    NSDictionary *generation = [theme[@"generation"] isKindOfClass:NSDictionary.class] ? theme[@"generation"] : nil;
    if ([generation[@"source"] isEqualToString:@"gallery"]) return @"From Gallery";
    if ([generation[@"source"] isEqualToString:@"migrated-v1"]) return @"Imported from v1";
    return @"Created";
}

- (NSString *)activeThemeTitle {
    ApolloThemeStore *store = [self store];
    if (store.activeSelectionKind == ApolloThemeSelectionApollo) return @"Apollo Theme";
    NSDictionary *active = [store activeTheme];
    return [active[@"name"] isKindOfClass:NSString.class] ? active[@"name"] : @"Unknown Theme";
}

- (BOOL)isRecoveryState {
    ApolloThemeStore *store = [self store];
    return store.runtimeDisabledDueToCrash && store.storedSelectionKind != ApolloThemeSelectionApollo;
}

// List-mode sections are constructed dynamically — the separate-themes
// switch and Preview don't exist in the crash-recovery state. Table section indices therefore must be mapped to
// their HS* kind before any comparison; every list helper below takes a KIND
// path (see listKindPath:), not a raw table index path.
- (NSArray<NSNumber *> *)listSectionKinds {
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray arrayWithObject:@(HSCurrent)];
    if (![self isRecoveryState]) [kinds addObjectsFromArray:@[@(HSSeparate), @(HSPreview)]];
    [kinds addObjectsFromArray:@[@(HSMyThemes), @(HSBrowse), @(HSAppearance), @(HSOptions)]];
    return kinds;
}

- (NSInteger)listSectionKind:(NSInteger)section {
    NSArray<NSNumber *> *kinds = [self listSectionKinds];
    return (section >= 0 && section < (NSInteger)kinds.count) ? kinds[section].integerValue : NSNotFound;
}

- (NSIndexPath *)listKindPath:(NSIndexPath *)ip {
    return [NSIndexPath indexPathForRow:ip.row inSection:[self listSectionKind:ip.section]];
}

- (BOOL)isMyThemesPlaceholder:(NSIndexPath *)ip {
    return !self.editingThemeID && ip.section == HSMyThemes
        && ip.row == 0 && [self myThemes].count == 0;
}

- (BOOL)isThemeIndexPath:(NSIndexPath *)ip themeOut:(NSDictionary **)themeOut {
    NSArray *themes = nil;
    NSInteger themeRow = ip.row;
    if (ip.section != HSMyThemes) return NO;
    themes = [self myThemes];
    if (themeRow < 0 || (NSUInteger)themeRow >= themes.count) return NO;
    if (themeOut) *themeOut = themes[themeRow];
    return YES;
}

- (void)applyThemeTint {
    UIColor *accent = [self themeAccentColor];
    UIColor *background = [self themeColorForToken:ApolloThemeTokenBackground
                                          fallback:UIColor.systemGroupedBackgroundColor];
    UIColor *separator = [self themeColorForToken:ApolloThemeTokenSeparator
                                         fallback:UIColor.separatorColor];

    self.view.tintColor = accent;
    self.tableView.tintColor = accent;
    self.navigationController.navigationBar.tintColor = accent;
    self.view.backgroundColor = background;
    self.tableView.backgroundColor = background;
    self.tableView.separatorColor = separator;
}

// The slot cards sit on a clear cell; the preview paints the theme it previews.
- (BOOL)isSelfDrawnListRow:(NSIndexPath *)ip {
    if (self.editingThemeID) return NO;
    if (ip.section == HSPreview) return YES;
    return ip.section == HSCurrent && ![self isRecoveryState];
}

- (void)applyThemeToCell:(UITableViewCell *)cell atIndexPath:(NSIndexPath *)ip {
    if (!cell || (self.editingThemeID && ip.section == ESPreview)) return;
    if ([self isSelfDrawnListRow:ip]) {
        if (ip.section != HSPreview) {
            cell.backgroundColor = UIColor.clearColor;
            cell.contentView.backgroundColor = UIColor.clearColor;
            cell.backgroundView = nil;
        }
        cell.selectedBackgroundView = nil;
        return;
    }

    UIColor *card = [self themeColorForToken:ApolloThemeTokenSecondaryBackground
                                    fallback:UIColor.secondarySystemGroupedBackgroundColor];
    UIColor *label = [self themeColorForToken:ApolloThemeTokenLabel
                                     fallback:UIColor.labelColor];
    UIColor *secondary = [self themeColorForToken:ApolloThemeTokenSecondaryLabel
                                         fallback:UIColor.secondaryLabelColor];
    UIColor *accent = [self themeAccentColor];

    cell.backgroundColor = card;
    cell.contentView.backgroundColor = card;
    cell.tintColor = accent;
    cell.imageView.tintColor = accent;
    cell.textLabel.textColor = label;
    cell.detailTextLabel.textColor = secondary;
    if (cell.accessoryView) cell.accessoryView.tintColor = accent;
    // A pop-up row's chevron stays secondary, like the system's.
    if (cell.accessoryView.tag == kPopUpChevronTag) cell.accessoryView.tintColor = secondary;
    cell.selectedBackgroundView = nil;

    if (!self.editingThemeID && ip.section == HSMyThemes && ![self isEmptyStateRow:ip]) {
        // Name keeps the label colour; the source glyph after it stays secondary.
        NSMutableAttributedString *text = [cell.textLabel.attributedText mutableCopy];
        if (text.length) {
            [text addAttribute:NSForegroundColorAttributeName value:label range:NSMakeRange(0, text.length)];
            NSRange glyph = [text.string rangeOfString:@"\uFFFC"];
            if (glyph.location != NSNotFound)
                [text addAttribute:NSForegroundColorAttributeName value:secondary range:glyph];
            cell.textLabel.attributedText = text;
        }
    }
    if ((!self.editingThemeID && (ip.section == HSCurrent && [self isRecoveryState] && ip.row > 0)) ||
        (self.editingThemeID && (ip.section == ESGenerate || ip.section == ESShare || ip.section == ESApply))) {
        cell.textLabel.textColor = accent;
    }
    if (self.editingThemeID && ip.section == ESDelete) {
        cell.textLabel.textColor = UIColor.systemRedColor; // stays destructive under any theme
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    ApolloLog(@"ThemeUI: viewDidLoad mode=%@ themeID=%@", self.editingThemeID ? @"editor" : @"list", self.editingThemeID ?: @"-");
    [self applyThemeTint];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72.0;
    // Without an estimate, a self-sizing multi-line footer (e.g. the Options
    // section's) can render its first pass using a too-short guessed height,
    // overlapping the section container above until the next layout pass
    // corrects it. Give it a realistic starting estimate.
    self.tableView.estimatedSectionFooterHeight = 60.0;
    self.tableView.sectionFooterHeight = UITableViewAutomaticDimension;
    if (self.editingThemeID) {
        NSDictionary *t = [[self store] themeWithID:self.editingThemeID];
        self.title = t[@"name"] ?: @"Edit Theme";
        // Open on the palette the user is LOOKING at: dark device -> dark
        // colours first, and vice versa. The VC's traits are authoritative
        // here (they include window-level appearance overrides).
        self.editingMode = CurrentAppearanceMode(self.traitCollection);
        [self recompilePreview];
    } else {
        self.title = @"Theme Manager";
        self.previewMode = CurrentAppearanceMode(self.traitCollection);
        UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                             target:nil action:nil];
        add.menu = [self addThemeMenu];
        add.accessibilityLabel = @"Add Theme";
        self.navigationItem.rightBarButtonItem = add;
        UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleThemeReorderGesture:)];
        press.minimumPressDuration = 0.16;
        press.cancelsTouchesInView = YES;
        press.delegate = self;
        [self.tableView addGestureRecognizer:press];
        self.reorderGesture = press;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Generate with AI follows the on-device model's availability.
    if (!self.editingThemeID) self.navigationItem.rightBarButtonItem.menu = [self addThemeMenu];
    self.darkModeOptions = nil;
    [self applyThemeTint];
    [self recompilePreview];
    [self.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // A drag cut short by leaving the page puts the row back.
    if (self.reorderActive) {
        self.reorderGesture.enabled = NO;
        self.reorderGesture.enabled = YES;
    }
    [self finishThemeReorderCancelled:YES];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.editingThemeID) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:kApolloThemeManagerMigrationNoteShownKey]) return;
    [defaults setBool:YES forKey:kApolloThemeManagerMigrationNoteShownKey];

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"Theme Manager moved"
                                            message:@"Theme Manager now lives in Appearance. This screen manages Apollo themes, gallery themes, created themes, imports, and AI generation."
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    // Follow the device into its new appearance, like the rest of the app,
    // until the user picks one here. Every theme change also flips the
    // window's style for one turn to repaint (ApolloThemeRuntimeInvalidate),
    // which would otherwise drop the slot a theme tap just applied to.
    if (!self.editingThemeID && !self.previewModeChosen &&
        previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        self.previewMode = CurrentAppearanceMode(self.traitCollection);
    }
    // Compiled themes hold both modes, so the compile cache stays warm here.
    [self applyThemeTint];
    [self.tableView reloadData];
}

- (void)recompilePreview {
    // Edits within the same wall-clock second share an updatedAt, so the
    // compile cache can't tell them apart — drop it on every recompile.
    [self.compileCache removeAllObjects];
    if (!self.editingThemeID) { self.previewCompiled = nil; return; }
    NSDictionary *t = [[self store] themeWithID:self.editingThemeID];
    self.previewCompiled = [ApolloCompiledTheme compiledThemeWithInput:t[@"input"]
                                                               variant:ApolloThemeVariantFromKey(t[@"variant"])
                                                       advancedEnabled:[t[kApolloThemeAdvancedOptionsEnabledKey] boolValue]];
}

- (UIColor *)previewColorForToken:(ApolloThemeToken)token {
    uint32_t rgb = [self.previewCompiled rgbForToken:token mode:self.editingMode];
    return ApolloThemeUIColorFromRGB(rgb);
}

// ===========================================================================
// Section layout
// ===========================================================================
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    // UITableView asks this whenever it reloads or updates its data, so the
    // built list rows are dropped here; plain scrolling reuses them.
    [self.listCellCache removeAllObjects];
    return self.editingThemeID ? ESCount : (NSInteger)[self listSectionKinds].count;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (self.editingThemeID) {
        BOOL advancedEnabled = [self advancedOptionsEnabledForTheme:[[self store] themeWithID:self.editingThemeID]];
        switch (section) {
            case ESName:     return 1;
            case ESVariant:  return 1;  // appearance mode (Light/Dark) only — variant is AI-only
            case ESColors:   return ApolloThemeDefaultInputKeys().count + ([self gradientEnabledForEditingTheme] ? 2 : 1);
            case ESAdvanced: return 2 + (advancedEnabled ? ApolloThemeAdvancedInputKeys().count : 0);
            case ESFont:     return 1;
            case ESGenerate: return 1;
            case ESPreview:  return 4;
            case ESShare:    return 1;
            case ESApply:    return 1;
            case ESDelete:   return 1;
        }
        return 0;
    }
    switch ([self listSectionKind:section]) {
        case HSCurrent:  return [self isRecoveryState] ? 3 : 1; // one row of slot cards
        case HSSeparate: return 1;
        case HSPreview:  return 1;
        case HSBrowse:   return 2;
        case HSAppearance: return ApolloThemeQuickSwitchAvailable() ? 2 : 1;
        case HSMyThemes: return MAX((NSInteger)[self myThemes].count, 1);
        case HSOptions:  return [self fixedOptionsRowCount] + (NSInteger)[self darkModeRows].count;
    }
    return 0;
}

- (NSInteger)fixedOptionsRowCount {
    return IsLiquidGlass() ? 3 : 2;
}

- (NSArray<NSDictionary *> *)darkModeRows {
    if (!_darkModeOptions) _darkModeOptions = [ApolloThemeDarkModeOptions() copy] ?: @[];
    return _darkModeOptions;
}

// The Themes section keeps one placeholder row while the list is empty.
- (BOOL)isEmptyStateRow:(NSIndexPath *)ip {
    return [self isMyThemesPlaceholder:ip];
}

// The Generate with AI row is shown only when the on-device model is actually
// available — mirrors v1's ApolloNewThemeSheetViewController hiding its AI card
// rather than showing a row that always errors on tap.
- (BOOL)aiRowVisible { return ApolloThemeAIIsAvailable(); }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (self.editingThemeID) {
        switch (section) {
            case ESColors:   return @"Colors";
            case ESAdvanced: return @"Advanced (optional)";
            case ESFont:     return @"Font";
            case ESPreview:  return @"Preview";
        }
        return nil;
    }
    switch ([self listSectionKind:section]) {
        case HSCurrent:  return [self isRecoveryState] ? @"Current" : @"Active Themes";
        case HSPreview:  return @"Preview";
        case HSBrowse:   return @"Browse";
        case HSAppearance: return @"Appearance";
        case HSMyThemes: return @"Your Themes";
        case HSOptions:  return @"Options";
    }
    return nil;
}

// Header and footer heights share frozenHeights under these row numbers.
static const NSInteger kFrozenHeaderRow = NSIntegerMax;
static const NSInteger kFrozenFooterRow = NSIntegerMax - 1;

- (NSString *)footerTextForSection:(NSInteger)section {
    if (self.editingThemeID && section == ESAdvanced)
        return @"Turn on advanced options to override text and separator colors.";
    if (self.editingThemeID && section == ESFont)
        return @"Used across the app while this theme is active. Applies immediately; the odd view catches up after scrolling or reopening.";
    if (self.editingThemeID && section == ESShare)
        return @"Share as an image (a picture of this theme with a QR code anyone can import) or as a theme file.";
    if (self.editingThemeID && section == ESApply)
        return @"Applying selects this theme and enables custom theming.";
    if (!self.editingThemeID && [self listSectionKind:section] == HSSeparate
        && [self store].separateThemesEnabled)
        return @"Tap a card to choose which appearance the preview shows and your theme taps apply to.";
    if (!self.editingThemeID && [self listSectionKind:section] == HSMyThemes && [self myThemes].count)
        return @"Touch and hold a theme to rename, duplicate, export, or delete it.";
    if (!self.editingThemeID && [self listSectionKind:section] == HSAppearance && ApolloThemeQuickSwitchAvailable())
        return @"If enabled, at any time long-press the top navigation bar to quickly toggle themes.";
    if (!self.editingThemeID && [self listSectionKind:section] == HSOptions && [self darkModeRows].count)
        return @"Pure Black affects Apollo themes only. Custom themes set their own dark background.";
    return nil;
}

// A plain titleForFooterInSection: string sits flush against the InsetGrouped
// section card above it — no top padding of its own. Building the footer as
// a view instead gives it real breathing room via a layout constraint,
// rather than a string with a leading newline standing in for spacing.
- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)section {
    NSString *text = [self footerTextForSection:section];
    BOOL appearance = !self.editingThemeID && [self listSectionKind:section] == HSAppearance;
    if (!text.length && !appearance) return nil;

    UIView *container = appearance ? self.appearanceFooter : nil;
    UILabel *label = container.subviews.firstObject;
    if (!container) {
        label = [UILabel new];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.numberOfLines = 0;
        container = [UIView new];
        container.clipsToBounds = YES; // collapsed while Quick Switch is hidden
        [container addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:20.0],
            [label.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-20.0],
            [label.topAnchor constraintEqualToAnchor:container.topAnchor constant:12.0],
            [label.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-8.0],
        ]];
        if (appearance) self.appearanceFooter = container;
    }
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    label.textColor = [self themeColorForToken:ApolloThemeTokenSecondaryLabel fallback:UIColor.secondaryLabelColor];
    return container;
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)section {
    NSNumber *frozen = self.frozenHeights[[NSIndexPath indexPathForRow:kFrozenFooterRow inSection:section]];
    // A grouped table reads 0 as "use the default".
    if (frozen) return MAX(frozen.doubleValue, CGFLOAT_MIN);
    if (![self footerTextForSection:section].length) return CGFLOAT_MIN;
    UIView *footer = [self tableView:tv viewForFooterInSection:section];
    // Measured at the width it's shown at. Self-sized, a footer view is
    // measured at the table's full width but laid out between the section
    // margins, which on the Duo's cover include the rail, so a footer that
    // fits one line at full width wraps to two there and is cut off.
    CGFloat width = CGRectGetWidth(tv.bounds) - tv.layoutMargins.left - tv.layoutMargins.right;
    if (width <= 0.0) return UITableViewAutomaticDimension;
    return [footer systemLayoutSizeFittingSize:CGSizeMake(width, 0.0)
                 withHorizontalFittingPriority:UILayoutPriorityRequired
                       verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
}

// ===========================================================================
// Cells
// ===========================================================================

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editingThemeID) return [self editorCellForIndexPath:ip];
    NSIndexPath *kindPath = [self listKindPath:ip];
    UITableViewCell *cell = self.listCellCache[kindPath];
    if (cell) return cell;
    CFTimeInterval start = CACurrentMediaTime();
    cell = [self listCellForIndexPath:kindPath];
    CFTimeInterval ms = (CACurrentMediaTime() - start) * 1000.0;
    if (ms > 8.0) ApolloLog(@"ThemeUI: slow list cell kind=%ld row=%ld %.1fms", (long)kindPath.section, (long)kindPath.row, ms);
    if (!self.listCellCache) self.listCellCache = [NSMutableDictionary dictionary];
    self.listCellCache[kindPath] = cell;
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    [self applyThemeToCell:cell atIndexPath:(self.editingThemeID ? ip : [self listKindPath:ip])];
    // The lifted row's slot stays empty, including when it scrolls back in.
    if (!self.editingThemeID) cell.hidden = [ip isEqual:self.reorderHiddenPath];
}

// While a row is lifted the table runs on exact heights, as the account
// switcher's always does. With estimates, each row move re-estimates the rows
// and sections out of view and re-measures the visible headers (which the
// shared settings styling has made taller since their first measurement), and
// the list drifts under the finger.
- (void)freezeTableGeometryForSection:(NSInteger)themeSection anchor:(NSIndexPath *)anchor {
    UITableView *tv = self.tableView;
    NSArray<NSDictionary *> *themes = [self myThemes];
    [self keepRowAtIndexPath:anchor inPlaceDuring:^{
        NSMutableDictionary<NSIndexPath *, NSNumber *> *heights = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSNumber *> *themeHeights = [NSMutableDictionary dictionary];
        for (NSInteger section = 0; section < tv.numberOfSections; section++) {
            heights[[NSIndexPath indexPathForRow:kFrozenHeaderRow inSection:section]] = @(CGRectGetHeight([tv rectForHeaderInSection:section]));
            heights[[NSIndexPath indexPathForRow:kFrozenFooterRow inSection:section]] = @(CGRectGetHeight([tv rectForFooterInSection:section]));
            NSInteger rows = [tv numberOfRowsInSection:section];
            for (NSInteger row = 0; row < rows; row++) {
                NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:section];
                NSNumber *height = @(CGRectGetHeight([tv rectForRowAtIndexPath:ip]));
                // Theme rows move, so their heights go with the theme.
                if (section == themeSection && row < (NSInteger)themes.count) {
                    themeHeights[themes[row][@"id"]] = height;
                } else {
                    heights[ip] = height;
                }
            }
        }
        self.frozenHeights = heights;
        self.frozenThemeRowHeights = themeHeights;
        self.frozenThemeSection = themeSection;
        self.savedHeightEstimates = UIEdgeInsetsMake(tv.estimatedRowHeight, tv.estimatedSectionHeaderHeight,
                                                     tv.estimatedSectionFooterHeight, 0.0);
        tv.estimatedRowHeight = 0.0;
        tv.estimatedSectionHeaderHeight = 0.0;
        tv.estimatedSectionFooterHeight = 0.0;
    }];
}

// Back to self-sizing. The reload rebuilds the headers unstyled, so they're
// measured as they were before the drag.
- (void)thawTableGeometryKeepingRowAtIndexPath:(NSIndexPath *)anchor {
    if (!self.frozenHeights) return;
    UITableView *tv = self.tableView;
    [self keepRowAtIndexPath:anchor inPlaceDuring:^{
        self.frozenHeights = nil;
        self.frozenThemeRowHeights = nil;
        UIEdgeInsets estimates = self.savedHeightEstimates;
        tv.estimatedRowHeight = estimates.top;
        tv.estimatedSectionHeaderHeight = estimates.left;
        tv.estimatedSectionFooterHeight = estimates.bottom;
        [tv reloadData];
    }];
}

// Keeps a row where it is on screen while `change` switches the table between
// estimated and exact heights. Rows out of view above it can be estimates or
// measurements depending on what the table has shown (and reading a row's rect
// can measure it), so the switch can move everything below them.
- (void)keepRowAtIndexPath:(NSIndexPath *)anchor inPlaceDuring:(void (NS_NOESCAPE ^)(void))change {
    UITableView *tv = self.tableView;
    UITableViewCell *cell = anchor ? [tv cellForRowAtIndexPath:anchor] : nil;
    CGFloat screenY = CGRectGetMinY(cell.frame) - tv.contentOffset.y;
    change();
    [tv layoutIfNeeded];
    // A second pass covers rows the first correction brings into view, whose
    // measured heights can move the anchor again.
    for (NSInteger pass = 0; cell && pass < 2; pass++) {
        UITableViewCell *now = [tv cellForRowAtIndexPath:anchor];
        if (!now) break;
        CGFloat delta = CGRectGetMinY(now.frame) - tv.contentOffset.y - screenY;
        if (fabs(delta) < 0.5) break;
        UIEdgeInsets inset = tv.adjustedContentInset;
        CGFloat minOffset = -inset.top;
        CGFloat maxOffset = MAX(minOffset, tv.contentSize.height + inset.bottom - CGRectGetHeight(tv.bounds));
        CGPoint offset = tv.contentOffset;
        offset.y = MIN(MAX(offset.y + delta, minOffset), maxOffset);
        tv.contentOffset = offset;
        [tv layoutIfNeeded];
    }
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.frozenHeights) {
        NSNumber *frozen = self.frozenHeights[ip];
        if (ip.section == self.frozenThemeSection) {
            NSArray<NSDictionary *> *themes = [self myThemes];
            if (ip.row < (NSInteger)themes.count) frozen = self.frozenThemeRowHeights[themes[ip.row][@"id"]];
        }
        if (frozen) return frozen.doubleValue;
    }
    return tv.rowHeight;
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section {
    NSNumber *frozen = self.frozenHeights[[NSIndexPath indexPathForRow:kFrozenHeaderRow inSection:section]];
    return frozen ? MAX(frozen.doubleValue, CGFLOAT_MIN) : tv.sectionHeaderHeight;
}

- (BOOL)tableView:(UITableView *)tv shouldHighlightRowAtIndexPath:(NSIndexPath *)ip {
    return self.editingThemeID || !(self.reorderTouchInZone || self.reorderActive);
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (@available(iOS 26.0, *)) {
        [super tableView:tableView willDisplayHeaderView:view forSection:section];
        if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        // The shared header callback owns typography and the native/custom
        // settings palette; keep its color for both labels and configurations.
        header.contentView.backgroundColor = UIColor.clearColor;
    } else {
        if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        header.textLabel.textColor = [self themeColorForToken:ApolloThemeTokenSecondaryLabel
                                                     fallback:UIColor.secondaryLabelColor];
        header.contentView.backgroundColor = UIColor.clearColor;
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *footer = (UITableViewHeaderFooterView *)view;
    footer.textLabel.textColor = [self themeColorForToken:ApolloThemeTokenSecondaryLabel
                                                 fallback:UIColor.secondaryLabelColor];
    footer.contentView.backgroundColor = UIColor.clearColor;
}

#pragma mark - List cells

- (UITableViewCell *)listCellForIndexPath:(NSIndexPath *)ip {
    ApolloThemeStore *store = [self store];
    if (ip.section == HSSeparate) return [self separateThemesSwitchCell];
    if (ip.section == HSCurrent) {
        if (![self isRecoveryState]) return [self slotCardsCell];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        if ([self isRecoveryState] && ip.row == 0) {
            cell.textLabel.text = @"Custom themes were disabled after a crash.";
            cell.detailTextLabel.text = [@"Last active: " stringByAppendingString:[self activeThemeTitle]];
            cell.detailTextLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if ([self isRecoveryState] && ip.row == 1) {
            cell.textLabel.text = @"Re-enable";
            cell.imageView.image = [UIImage systemImageNamed:@"checkmark.circle"];
            return cell;
        }
        if ([self isRecoveryState] && ip.row == 2) {
            cell.textLabel.text = @"Use Apollo Theme";
            cell.imageView.image = [UIImage systemImageNamed:@"paintpalette"];
            return cell;
        }
        return cell;
    }
    if (ip.section == HSPreview) return [self listPreviewCell];
    if (ip.section == HSAppearance) {
        if (ip.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"Enable Quick Switch";
            cell.imageView.image = [UIImage systemImageNamed:@"arrow.triangle.2.circlepath"];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = ApolloThemeQuickSwitchEnabled();
            [sw addTarget:self action:@selector(quickSwitchSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        __weak __typeof__(self) weakSelf = self;
        return ApolloThemeAppAppearanceCell(self,
            [self themeColorForToken:ApolloThemeTokenLabel fallback:UIColor.labelColor],
            [self themeColorForToken:ApolloThemeTokenSecondaryLabel fallback:UIColor.secondaryLabelColor],
            ^{ [weakSelf appAppearanceDidChange]; });
    }
    if (ip.section == HSBrowse) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        if (ip.row == 0) {
            cell.textLabel.text = @"Theme Gallery";
            cell.detailTextLabel.text = [self galleryBrowseDetail];
            cell.imageView.image = [UIImage systemImageNamed:@"square.grid.2x2"];
        } else {
            cell.textLabel.text = @"Apollo Themes";
            cell.detailTextLabel.text = [self apolloBrowseDetail];
            cell.imageView.image = [UIImage systemImageNamed:@"paintpalette"];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (ip.section == HSOptions) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        NSInteger darkIndex = ip.row - [self fixedOptionsRowCount];
        if (darkIndex >= 0) {
            NSArray<NSDictionary *> *rows = [self darkModeRows];
            if (darkIndex >= (NSInteger)rows.count) return cell;
            NSString *title = rows[darkIndex][@"title"];
            cell.textLabel.text = title;
            cell.imageView.image = [UIImage systemImageNamed:DarkModeOptionSymbol(title)];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = [rows[darkIndex][@"on"] boolValue];
            [sw addTarget:self action:@selector(darkModeSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (ip.row == HSOptionsNavButtonAccent) {
            cell.textLabel.text = @"Accent Navigation Buttons";
            cell.imageView.image = [UIImage systemImageNamed:@"hand.tap"];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = sAccentNavigationButtons;
            [sw addTarget:self action:@selector(accentNavigationButtonsSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (ip.row == HSOptionsTabIconTint) {
            cell.textLabel.text = @"Tint Tab Bar Icons";
            cell.imageView.image = [UIImage systemImageNamed:@"paintbrush"];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = sTintInactiveTabIcons;
            [sw addTarget:self action:@selector(tintTabBarIconsSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (ip.row == HSOptionsCommentsTheme) {
            cell.textLabel.text = @"Comments Theme";
            cell.detailTextLabel.text = [self commentsThemeDetail];
            cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
            cell.detailTextLabel.minimumScaleFactor = 0.8;
            cell.imageView.image = [UIImage systemImageNamed:@"text.bubble"];
            [self attachCommentsThemeMenuToCell:cell];
        }
        return cell;
    }
    if (ip.section == HSMyThemes) {
        UITableViewCellStyle style = [self isEmptyStateRow:ip] ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault;
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:nil];
        if ([self isEmptyStateRow:ip]) {
            cell.textLabel.text = @"No custom themes yet";
            cell.textLabel.textColor = UIColor.secondaryLabelColor;
            cell.detailTextLabel.text = @"Tap + to create, generate, or import one, or start from the gallery.";
            cell.detailTextLabel.textColor = UIColor.tertiaryLabelColor;
            cell.detailTextLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }

        NSDictionary *theme = nil;
        if ([self isThemeIndexPath:ip themeOut:&theme]) {
            BOOL lightSelected = store.customThemeEnabled &&
                [store isCustomThemeID:theme[@"id"] selectedForMode:ApolloThemeModeLight];
            BOOL darkSelected = store.customThemeEnabled &&
                [store isCustomThemeID:theme[@"id"] selectedForMode:ApolloThemeModeDark];
            BOOL active = lightSelected || darkSelected;
            cell.textLabel.attributedText = [self listTitleForTheme:theme font:cell.textLabel.font];
            cell.textLabel.numberOfLines = 0;
            cell.imageView.image = [self paletteDotsForTheme:theme mode:self.previewMode];
            NSString *origin = [self originDetailForTheme:theme];
            cell.accessibilityLabel = theme[@"name"];
            cell.accessibilityValue = active ? [origin stringByAppendingString:@", Active"] : origin;
            NSString *themeID = [theme[@"id"] copy];
            // Edit uses the long-press menu's Edit symbol.
            UIButton *edit = [UIButton buttonWithType:UIButtonTypeSystem];
            UIImageSymbolConfiguration *editCfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
            [edit setImage:[UIImage systemImageNamed:@"slider.horizontal.3" withConfiguration:editCfg] forState:UIControlStateNormal];
            edit.tintColor = self.view.tintColor;
            edit.accessibilityLabel = @"Edit Theme";
            [edit.widthAnchor constraintEqualToConstant:32.0].active = YES;
            [edit.heightAnchor constraintEqualToConstant:32.0].active = YES;
            __weak typeof(self) weakSelf = self;
            [edit addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                [weakSelf openEditorForThemeID:themeID];
            }] forControlEvents:UIControlEventTouchUpInside];

            NSMutableArray<UIView *> *accessories = [NSMutableArray array];
            if (active) {
                if (store.separateThemesEnabled) {
                    if (lightSelected && darkSelected) {
                        [accessories addObject:ThemeModeIndicator(@"checkmark", self.view.tintColor)];
                    } else {
                        if (lightSelected) [accessories addObject:ThemeModeIndicator(@"sun.max.fill", self.view.tintColor)];
                        if (darkSelected) [accessories addObject:ThemeModeIndicator(@"moon.fill", self.view.tintColor)];
                    }
                } else {
                    [accessories addObject:ThemeModeIndicator(@"checkmark", self.view.tintColor)];
                }
            }
            [accessories addObject:edit];
            [accessories addObject:[self reorderHandle]];
            UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:accessories];
            stack.axis = UILayoutConstraintAxisHorizontal;
            stack.alignment = UIStackViewAlignmentCenter;
            stack.spacing = 6.0;
            // An accessoryView is frame-based; a zero-sized stack renders as nothing.
            CGSize sz = [stack systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
            stack.frame = CGRectMake(0, 0, sz.width, MAX(sz.height, 32.0));
            cell.accessoryView = stack;
            NSInteger count = (NSInteger)[self myThemes].count;
            cell.accessibilityCustomActions = [self moveActionsForThemeID:themeID row:ip.row count:count];
            return cell;
        }
        return cell;
    }
    return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
}

#pragma mark - List: theme row extras

// Clips a lifted row's layer to the card shape of the slot it's over.
static void SetThemeCardMask(UIView *view, CGRect frame, CACornerMask corners, CGFloat radius) {
    UIView *mask = view.maskView ?: [UIView new];
    mask.backgroundColor = UIColor.blackColor;
    mask.frame = frame;
    mask.layer.cornerRadius = radius;
    mask.layer.maskedCorners = corners;
    mask.layer.cornerCurve = kCACornerCurveContinuous;
    view.maskView = mask;
}

// The account switcher's handle. The table's reorder press starts on it.
- (UIView *)reorderHandle {
    UIImage *glyph = [UIImage systemImageNamed:@"line.3.horizontal"]   // iOS 15+
        ?: [UIImage systemImageNamed:@"line.horizontal.3"];
    UIImageView *handle = [[UIImageView alloc] initWithImage:glyph];
    handle.contentMode = UIViewContentModeCenter;
    handle.tintColor = [self themeColorForToken:ApolloThemeTokenTertiaryLabel fallback:UIColor.tertiaryLabelColor];
    handle.isAccessibilityElement = NO;
    [handle.widthAnchor constraintEqualToConstant:28.0].active = YES;
    [handle.heightAnchor constraintEqualToConstant:28.0].active = YES;
    return handle;
}

// Like the account switcher: a theme row's trailing 52pt (its handle) is the
// reorder zone.
- (BOOL)isReorderZonePoint:(CGPoint)point indexPath:(NSIndexPath **)ipOut {
    if (self.editingThemeID) return NO;
    UITableView *tv = self.tableView;
    NSIndexPath *ip = [tv indexPathForRowAtPoint:point];
    if (!ip || ![self isThemeIndexPath:[self listKindPath:ip] themeOut:nil] || [self myThemes].count < 2) return NO;
    UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
    if (!cell) return NO;
    CGPoint cellPoint = [cell convertPoint:point fromView:tv];
    BOOL rightToLeft = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    BOOL inZone = rightToLeft ? cellPoint.x <= 52.0 : cellPoint.x >= CGRectGetWidth(cell.bounds) - 52.0;
    if (inZone && ipOut) *ipOut = ip;
    return inZone;
}

- (NSArray<UIAccessibilityCustomAction *> *)moveActionsForThemeID:(NSString *)themeID row:(NSInteger)row count:(NSInteger)count {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIAccessibilityCustomAction *> *actions = [NSMutableArray array];
    if (row > 0) {
        [actions addObject:[[UIAccessibilityCustomAction alloc] initWithName:@"Move Up"
            actionHandler:^BOOL(UIAccessibilityCustomAction *a) { return [weakSelf moveThemeID:themeID toRow:row - 1]; }]];
    }
    if (row + 1 < count) {
        [actions addObject:[[UIAccessibilityCustomAction alloc] initWithName:@"Move Down"
            actionHandler:^BOOL(UIAccessibilityCustomAction *a) { return [weakSelf moveThemeID:themeID toRow:row + 1]; }]];
    }
    return actions;
}

- (BOOL)moveThemeID:(NSString *)themeID toRow:(NSInteger)row {
    if (self.reorderActive || row < 0 || row >= (NSInteger)[self myThemes].count) return NO;
    [[self store] moveThemeID:themeID toIndex:(NSUInteger)row];
    [self.tableView reloadData];
    return YES;
}

#pragma mark - List: theme reorder (same behavior as the account switcher)

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    // A touch on the handle never highlights or applies its row.
    if (gestureRecognizer == self.reorderGesture) {
        self.reorderTouchInZone = [self isReorderZonePoint:[touch locationInView:self.tableView] indexPath:NULL];
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.reorderGesture) return YES;
    // reorderWrapper outlives the drag until the lifted row has settled.
    if (self.reorderActive || self.reorderWrapper) return NO;
    NSIndexPath *ip = nil;
    if (![self isReorderZonePoint:[gestureRecognizer locationInView:self.tableView] indexPath:&ip]) return NO;
    // Never while a row's swipe actions are open.
    for (UITableViewCell *visible in self.tableView.visibleCells) {
        if (visible.isEditing || visible.showingDeleteConfirmation) return NO;
    }
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:ip];
    UIView *hit = [cell hitTest:[gestureRecognizer locationInView:cell] withEvent:nil];
    for (UIView *view = hit; view && view != cell; view = view.superview) {
        if ([view isKindOfClass:UIControl.class]) return NO;
    }
    return YES;
}

- (void)handleThemeReorderGesture:(UILongPressGestureRecognizer *)gestureRecognizer {
    CGPoint point = [gestureRecognizer locationInView:self.tableView];
    switch (gestureRecognizer.state) {
        case UIGestureRecognizerStateBegan:
            [self beginThemeReorderAtPoint:point];
            break;
        case UIGestureRecognizerStateChanged: {
            if (!self.reorderActive) return;
            self.reorderLatestPoint = point;
            CGPoint center = self.reorderWrapper.center;
            center.y = point.y + self.reorderTouchOffsetY;
            self.reorderWrapper.center = center;
            [self evaluateThemeReorderDestination];
            break;
        }
        case UIGestureRecognizerStateEnded:
            [self finishThemeReorderCancelled:NO];
            break;
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            [self finishThemeReorderCancelled:YES];
            break;
        default:
            break;
    }
}

- (void)beginThemeReorderAtPoint:(CGPoint)point {
    UITableView *tv = self.tableView;
    NSIndexPath *ip = [tv indexPathForRowAtPoint:point];
    if (!ip || ![tv cellForRowAtIndexPath:ip]) return;
    // Frozen first, so the row is lifted from where the frozen layout has it.
    // It stays put on screen, but the content under the finger can move.
    CGFloat offsetBefore = tv.contentOffset.y;
    [self freezeTableGeometryForSection:ip.section anchor:ip];
    point.y += tv.contentOffset.y - offsetBefore;
    UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
    UIView *snapshot = [cell snapshotViewAfterScreenUpdates:NO];
    if (!cell || !snapshot) {
        [self thawTableGeometryKeepingRowAtIndexPath:ip];
        return;
    }

    CGRect frame = [cell convertRect:cell.bounds toView:tv];
    UIView *wrapper = [[UIView alloc] initWithFrame:frame];
    wrapper.backgroundColor = UIColor.clearColor;
    wrapper.layer.shadowColor = UIColor.blackColor.CGColor;
    wrapper.layer.shadowOpacity = 0.18;
    wrapper.layer.shadowRadius = 8.0;
    wrapper.layer.shadowOffset = CGSizeMake(0.0, 3.0);
    UIView *cellBackground = cell.backgroundView;
    CGRect cardFrame = cellBackground ? [cellBackground convertRect:cellBackground.bounds toView:cell] : cell.bounds;
    if (CGRectIsEmpty(cardFrame) || !CGRectContainsRect(cell.bounds, cardFrame)) cardFrame = cell.bounds;

    // The snapshot keeps the source row's transparent rounded corners. A patch
    // of the rendered card, stretched beneath it, fills them when the row
    // moves to a square middle slot.
    CGRect sampleRect = CGRectMake(CGRectGetMaxX(cardFrame) - 8.0, CGRectGetMidY(cardFrame) - 1.0, 2.0, 2.0);
    UIView *background = [cell resizableSnapshotViewFromRect:sampleRect afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero];
    if (!background) {
        background = [UIView new];
        background.backgroundColor = [self themeColorForToken:ApolloThemeTokenSecondaryBackground
                                                     fallback:UIColor.secondarySystemGroupedBackgroundColor];
    }
    background.frame = cardFrame;
    [wrapper addSubview:background];
    snapshot.frame = wrapper.bounds;
    snapshot.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [wrapper addSubview:snapshot];
    [tv addSubview:wrapper];

    self.reorderWrapper = wrapper;
    self.reorderBackground = background;
    self.reorderSnapshot = snapshot;
    self.reorderThemes = [self myThemes];
    self.reorderSection = ip.section;
    self.reorderOriginalRow = ip.row;
    self.reorderCurrentRow = ip.row;
    self.reorderHiddenPath = ip;
    self.reorderTouchOffsetY = CGRectGetMidY(frame) - point.y;
    self.reorderCardFrame = cardFrame;
    self.reorderCornerRadius = ApolloPinnedPreviewSectionCornerRadius(tv);
    self.reorderLatestPoint = point;
    self.reorderActive = YES;
    // Keep the drag from also scrolling the page; autoscroll moves it instead.
    tv.panGestureRecognizer.enabled = NO;
    self.reorderFeedback = [UISelectionFeedbackGenerator new];
    [self.reorderFeedback prepare];
    cell.hidden = YES;
    [self updateThemeReorderSnapshotCorners];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(reorderAutoscrollTick:)];
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    self.reorderAutoscroll = link;
    ApolloLog(@"ThemeUI: reorder began at row %ld", (long)ip.row);
}

- (void)updateThemeReorderSnapshotCorners {
    UIView *wrapper = self.reorderWrapper;
    if (!wrapper) return;
    NSInteger row = self.reorderCurrentRow;
    NSInteger count = (NSInteger)[self myThemes].count;
    CACornerMask corners = 0;
    UIRectCorner rectCorners = 0;
    if (row == 0) {
        corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        rectCorners |= UIRectCornerTopLeft | UIRectCornerTopRight;
    }
    if (row == count - 1) {
        corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        rectCorners |= UIRectCornerBottomLeft | UIRectCornerBottomRight;
    }
    CGRect cardFrame = self.reorderCardFrame;
    CGFloat radius = self.reorderCornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    SetThemeCardMask(self.reorderSnapshot, cardFrame, corners, radius);
    SetThemeCardMask(self.reorderBackground, self.reorderBackground.bounds, corners, radius);
    wrapper.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:cardFrame
                                                      byRoundingCorners:rectCorners
                                                            cornerRadii:CGSizeMake(radius, radius)].CGPath;
    [CATransaction commit];
}

// Moved rows keep VoiceOver's Move Up/Down in step with their position.
- (void)refreshVisibleThemeRows {
    UITableView *tv = self.tableView;
    NSArray<NSDictionary *> *themes = [self myThemes];
    NSInteger count = (NSInteger)themes.count;
    for (NSIndexPath *ip in tv.indexPathsForVisibleRows) {
        if (ip.section != self.reorderSection || ip.row >= count) continue;
        UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
        cell.accessibilityCustomActions = [self moveActionsForThemeID:themes[ip.row][@"id"] row:ip.row count:count];
    }
}

- (void)evaluateThemeReorderDestination {
    if (!self.reorderActive || self.reorderTransitioning) return;
    UITableView *tv = self.tableView;
    NSInteger section = self.reorderSection;
    CGRect dragFrame = self.reorderWrapper.frame;
    NSInteger current = self.reorderCurrentRow;
    NSInteger destination = current;
    NSInteger last = (NSInteger)self.reorderThemes.count - 1;

    // The furthest row the lifted row covers past the trigger, in one pass, as
    // the account switcher does. The switcher triggers at 30% of a row, but
    // right after that swap the lifted row covers the row it just passed by
    // 70% and swaps back, so a finger held still flips two rows forever. Past
    // half, the reverse trigger is out of reach until the finger moves back.
    static const CGFloat kSwapOverlap = 0.55;
    for (NSInteger row = current + 1; row <= last; row++) {
        CGRect candidate = [tv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
        CGFloat boundary = CGRectGetMinY(candidate) + CGRectGetHeight(candidate) * kSwapOverlap;
        if (CGRectGetMaxY(dragFrame) < boundary) break;
        destination = row;
    }
    if (destination == current) {
        for (NSInteger row = current - 1; row >= 0; row--) {
            CGRect candidate = [tv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
            CGFloat boundary = CGRectGetMaxY(candidate) - CGRectGetHeight(candidate) * kSwapOverlap;
            if (CGRectGetMinY(dragFrame) > boundary) break;
            destination = row;
        }
    }
    if (destination == current) return;

    NSMutableArray<NSDictionary *> *themes = [self.reorderThemes mutableCopy];
    NSDictionary *moved = themes[current];
    [themes removeObjectAtIndex:current];
    [themes insertObject:moved atIndex:destination];
    self.reorderThemes = themes;
    self.reorderCurrentRow = destination;
    [self.listCellCache removeAllObjects];
    NSIndexPath *from = [NSIndexPath indexPathForRow:current inSection:section];
    NSIndexPath *to = [NSIndexPath indexPathForRow:destination inSection:section];
    self.reorderHiddenPath = to;
    [self updateThemeReorderSnapshotCorners];
    [self.reorderFeedback selectionChanged];
    [self.reorderFeedback prepare];
    self.reorderTransitioning = YES;
    [UIView animateWithDuration:0.35
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction |
                                UIViewAnimationOptionCurveEaseOut
                     animations:^{
        [tv performBatchUpdates:^{
            [tv moveRowAtIndexPath:from toIndexPath:to];
        } completion:nil];
    } completion:^(__unused BOOL finished) {
        self.reorderTransitioning = NO;
        if (self.reorderFinishPending) {
            [self finishThemeReorderCancelled:self.reorderFinishCancelled];
        } else {
            [self evaluateThemeReorderDestination];
        }
    }];
    [tv cellForRowAtIndexPath:to].hidden = YES;
    [self refreshVisibleThemeRows];
}

// Scrolls while the finger rests near the top or bottom edge and more of Your
// Themes lies past it. The switcher's short list never needs this.
- (void)reorderAutoscrollTick:(CADisplayLink *)link {
    if (!self.reorderActive) return;
    UITableView *tv = self.tableView;
    UIEdgeInsets inset = tv.adjustedContentInset;
    CGFloat top = tv.contentOffset.y + inset.top;
    CGFloat bottom = tv.contentOffset.y + CGRectGetHeight(tv.bounds) - inset.bottom;
    CGFloat fingerY = self.reorderLatestPoint.y;
    // Up to 8pt a frame, faster the deeper the finger is in the edge band.
    const CGFloat edge = 56.0;
    CGFloat step = 0.0;
    if (fingerY < top + edge) step = -8.0 * MIN(1.0, (top + edge - fingerY) / edge);
    else if (fingerY > bottom - edge) step = 8.0 * MIN(1.0, (fingerY - (bottom - edge)) / edge);
    if (step == 0.0) return;

    NSInteger section = self.reorderSection;
    NSInteger count = [tv numberOfRowsInSection:section];
    if (count < 1) return;
    CGRect first = [tv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
    CGRect last = [tv rectForRowAtIndexPath:[NSIndexPath indexPathForRow:count - 1 inSection:section]];
    if (step < 0.0 && CGRectGetMinY(first) >= top) return;
    if (step > 0.0 && CGRectGetMaxY(last) <= bottom) return;

    CGFloat minOffset = -inset.top;
    CGFloat maxOffset = MAX(minOffset, tv.contentSize.height + inset.bottom - CGRectGetHeight(tv.bounds));
    CGFloat offset = MAX(minOffset, MIN(maxOffset, tv.contentOffset.y + step));
    CGFloat delta = offset - tv.contentOffset.y;
    if (fabs(delta) < 0.5) return;
    tv.contentOffset = CGPointMake(tv.contentOffset.x, offset);
    // The lifted row rides with the finger, not the content.
    self.reorderLatestPoint = CGPointMake(self.reorderLatestPoint.x, fingerY + delta);
    CGPoint center = self.reorderWrapper.center;
    center.y += delta;
    self.reorderWrapper.center = center;
    [self evaluateThemeReorderDestination];
}

// Saves the move once, on release; a cancelled drag puts the row back.
- (void)finishThemeReorderCancelled:(BOOL)cancelled {
    if (!self.reorderActive) return;
    if (self.reorderTransitioning) {
        self.reorderFinishPending = YES;
        self.reorderFinishCancelled = cancelled;
        return;
    }
    [self.reorderAutoscroll invalidate];
    self.reorderAutoscroll = nil;
    UITableView *tv = self.tableView;
    NSInteger section = self.reorderSection;
    NSInteger original = self.reorderOriginalRow;
    NSInteger destination = self.reorderCurrentRow;
    NSString *themeID = self.reorderThemes[destination][@"id"];
    self.reorderThemes = nil;
    if (cancelled) destination = original;
    NSIndexPath *destinationPath = [NSIndexPath indexPathForRow:destination inSection:section];
    self.reorderHiddenPath = destinationPath;
    if (cancelled) {
        [tv reloadData];
    } else if (destination != original && themeID) {
        [[self store] moveThemeID:themeID toIndex:(NSUInteger)destination];
    }
    [self.listCellCache removeAllObjects];
    self.reorderCurrentRow = destination;
    [self updateThemeReorderSnapshotCorners];
    self.reorderActive = NO;
    self.reorderFinishPending = NO;
    self.reorderTouchInZone = NO;
    self.reorderFeedback = nil;
    tv.panGestureRecognizer.enabled = YES;
    ApolloLog(@"ThemeUI: reorder %@ row %ld -> %ld", cancelled ? @"cancelled" : @"ended", (long)original, (long)destination);

    [tv layoutIfNeeded];
    CGRect rowRect = [tv rectForRowAtIndexPath:destinationPath];
    UIView *wrapper = self.reorderWrapper;
    CGRect target = wrapper.frame;
    target.origin.y = CGRectGetMinY(rowRect);
    target.size.height = CGRectGetHeight(rowRect);
    [UIView animateWithDuration:0.18
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        wrapper.frame = target;
    } completion:^(__unused BOOL finished) {
        [wrapper removeFromSuperview];
        self.reorderWrapper = nil;
        self.reorderBackground = nil;
        self.reorderSnapshot = nil;
        self.reorderHiddenPath = nil;
        // Also rebuilds the rows, whose VoiceOver actions depend on position.
        [self thawTableGeometryKeepingRowAtIndexPath:destinationPath];
    }];
}

#pragma mark - List: slots and preview

// Three overlapping dots: page background, accent, text.
UIImage *ApolloThemePaletteDotsImage(UIColor *background, UIColor *accent, UIColor *label) {
    const CGFloat d = 16.0, step = 11.0;
    NSArray<UIColor *> *colors = @[background ?: UIColor.systemBackgroundColor,
                                   accent ?: UIColor.systemBlueColor,
                                   label ?: UIColor.labelColor];
    CGSize size = CGSizeMake(d + step * (colors.count - 1) + 2, d + 2);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        for (NSUInteger i = 0; i < colors.count; i++) {
            CGRect rect = CGRectMake(1 + step * i, 1, d, d);
            UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:rect];
            [colors[i] setFill];
            [dot fill];
            // A hairline keeps a dot visible against a card of the same color.
            [[UIColor.separatorColor colorWithAlphaComponent:0.6] setStroke];
            dot.lineWidth = 1.0;
            [dot stroke];
        }
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UITraitCollection *TraitsForMode(ApolloThemeMode mode) {
    return [UITraitCollection traitCollectionWithUserInterfaceStyle:
            mode == ApolloThemeModeDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight];
}

// The custom or gallery theme shown in a slot, or nil while Apollo's own
// theme is in charge of that appearance.
- (NSDictionary *)slotThemeForMode:(ApolloThemeMode)mode {
    ApolloThemeStore *store = [self store];
    return store.customThemeEnabled ? [store themeForMode:mode] : nil;
}

- (BOOL)isGalleryTheme:(NSDictionary *)theme {
    return [ApolloThemeOriginForTheme(theme) isEqualToString:kApolloThemeOriginGallery];
}

// A theme's color for one appearance; with no theme, the live page color
// resolved for that appearance (Apollo's own theme).
- (UIColor *)colorForToken:(ApolloThemeToken)token theme:(NSDictionary *)theme mode:(ApolloThemeMode)mode {
    ApolloCompiledTheme *compiled = theme ? [self compiledForTheme:theme] : nil;
    if (compiled) return ApolloThemeUIColorFromRGB([compiled rgbForToken:token mode:mode]);
    UIColor *fallback = UIColor.labelColor;
    switch (token) {
        case ApolloThemeTokenBackground:          fallback = UIColor.systemGroupedBackgroundColor; break;
        case ApolloThemeTokenSecondaryBackground: fallback = UIColor.secondarySystemGroupedBackgroundColor; break;
        case ApolloThemeTokenSecondaryLabel:      fallback = UIColor.secondaryLabelColor; break;
        case ApolloThemeTokenSeparator:           fallback = UIColor.separatorColor; break;
        case ApolloThemeTokenAccent:              fallback = UIColor.systemBlueColor; break;
        default: break;
    }
    return [[self themeColorForToken:token fallback:fallback] resolvedColorWithTraitCollection:TraitsForMode(mode)];
}

- (UIImage *)paletteDotsForTheme:(NSDictionary *)theme mode:(ApolloThemeMode)mode {
    return ApolloThemePaletteDotsImage([self colorForToken:ApolloThemeTokenBackground theme:theme mode:mode],
                            [self colorForToken:ApolloThemeTokenAccent theme:theme mode:mode],
                            [self colorForToken:ApolloThemeTokenLabel theme:theme mode:mode]);
}

- (NSString *)originSymbolForTheme:(NSDictionary *)theme {
    NSString *origin = ApolloThemeOriginForTheme(theme);
    if ([origin isEqualToString:kApolloThemeOriginImported]) return @"square.and.arrow.down";
    if ([origin isEqualToString:kApolloThemeOriginGenerated]) return @"sparkles";
    NSDictionary *generation = [theme[@"generation"] isKindOfClass:NSDictionary.class] ? theme[@"generation"] : nil;
    if ([generation[@"source"] isEqualToString:@"gallery"]) return @"square.grid.2x2";
    return @"paintbrush.pointed";
}

// "Name  <source glyph>". applyThemeToCell: recolours both parts.
- (NSAttributedString *)listTitleForTheme:(NSDictionary *)theme font:(UIFont *)font {
    NSString *name = [theme[@"name"] isKindOfClass:NSString.class] ? theme[@"name"] : @"Theme";
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:name
                                                                            attributes:@{ NSFontAttributeName: font }];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithFont:
        [UIFont systemFontOfSize:font.pointSize * 0.75] scale:UIImageSymbolScaleSmall];
    UIImage *glyph = [[UIImage systemImageNamed:[self originSymbolForTheme:theme] withConfiguration:cfg]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if (glyph) {
        NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
        attachment.image = glyph;
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"  " attributes:@{ NSFontAttributeName: font }]];
        NSMutableAttributedString *glyphString =
            [[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
        [glyphString addAttribute:NSForegroundColorAttributeName value:UIColor.secondaryLabelColor
                            range:NSMakeRange(0, glyphString.length)];
        [out appendAttributedString:glyphString];
    }
    return out;
}

// Apollo's stock theme name, read even while a custom theme holds the other slot.
- (NSString *)apolloStockThemeName {
    NSString *raw = [NSUserDefaults.standardUserDefaults stringForKey:@"AppColorTheme"];
    if (!raw.length) raw = [ApolloGroupSuite() stringForKey:@"AppColorTheme"];
    if ([raw isEqualToString:[[self store] runtimeDonorTheme]]) raw = [self store].previousApolloTheme;
    return raw.length ? SpacedThemeName(raw) : @"Default";
}

- (NSString *)slotActionTitleForTheme:(NSDictionary *)theme {
    if (!theme) return @"Change";
    return [self isGalleryTheme:theme] ? @"Copy & Edit" : @"Edit";
}

- (void)performSlotActionForMode:(ApolloThemeMode)mode {
    NSDictionary *theme = [self slotThemeForMode:mode];
    if (!theme) { [self openApolloThemePicker]; return; }
    if ([self isGalleryTheme:theme]) { [self customizeGalleryThemeForMode:mode]; return; }
    NSString *themeID = theme[@"id"];
    if (themeID.length) [self openEditorForThemeID:themeID];
}

- (void)selectPreviewMode:(ApolloThemeMode)mode {
    self.previewModeChosen = YES;
    if (mode == self.previewMode) return;
    self.previewMode = mode;
    UISelectionFeedbackGenerator *fb = [[UISelectionFeedbackGenerator alloc] init];
    [fb selectionChanged];
    [self.tableView reloadData];
}

- (UIView *)slotCardForMode:(ApolloThemeMode)mode separate:(BOOL)separate {
    NSDictionary *theme = [self slotThemeForMode:mode];
    UIColor *accent = [self themeAccentColor];
    UIColor *label = [self themeColorForToken:ApolloThemeTokenLabel fallback:UIColor.labelColor];
    UIColor *secondary = [self themeColorForToken:ApolloThemeTokenSecondaryLabel fallback:UIColor.secondaryLabelColor];
    BOOL targeted = separate && mode == self.previewMode;

    UIControl *card = [[UIControl alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [self themeColorForToken:ApolloThemeTokenSecondaryBackground
                                           fallback:UIColor.secondarySystemGroupedBackgroundColor];
    // Same radius as the section corners the cell clips to, so the outer
    // corners (and the selected card's border) aren't cut off.
    card.layer.cornerRadius = ApolloPinnedPreviewSectionCornerRadius(self.tableView);
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = targeted ? 2.0 : 0.0;
    card.layer.borderColor = [accent resolvedColorWithTraitCollection:self.traitCollection].CGColor;

    NSString *symbol = !separate ? @"circle.lefthalf.filled" : (mode == ApolloThemeModeDark ? @"moon.fill" : @"sun.max.fill");
    NSString *heading = !separate ? @"Light and Dark" : (mode == ApolloThemeModeDark ? @"Dark" : @"Light");
    UIFont *footnote = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    NSMutableAttributedString *head = [[NSMutableAttributedString alloc] init];
    NSTextAttachment *icon = [[NSTextAttachment alloc] init];
    icon.image = [[UIImage systemImageNamed:symbol withConfiguration:
                   [UIImageSymbolConfiguration configurationWithFont:footnote scale:UIImageSymbolScaleSmall]]
                  imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [head appendAttributedString:[NSAttributedString attributedStringWithAttachment:icon]];
    [head appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:heading]]];
    [head addAttributes:@{ NSFontAttributeName: footnote, NSForegroundColorAttributeName: targeted ? accent : secondary }
                  range:NSMakeRange(0, head.length)];
    UILabel *headLabel = [[UILabel alloc] init];
    headLabel.attributedText = head;
    headLabel.adjustsFontForContentSizeCategory = YES;

    UIImageView *dots = [[UIImageView alloc] initWithImage:[self paletteDotsForTheme:theme mode:mode]];
    dots.contentMode = UIViewContentModeLeft;

    UILabel *name = [[UILabel alloc] init];
    name.text = theme ? ([theme[@"name"] isKindOfClass:NSString.class] ? theme[@"name"] : @"Theme")
                      : [self apolloStockThemeName];
    name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    name.adjustsFontForContentSizeCategory = YES;
    name.textColor = label;
    name.numberOfLines = 2;

    UILabel *kind = [[UILabel alloc] init];
    kind.text = theme ? [self originDetailForTheme:theme] : @"Apollo Theme";
    if ([self isGalleryTheme:theme]) kind.text = @"From Gallery";
    kind.font = footnote;
    kind.adjustsFontForContentSizeCategory = YES;
    kind.textColor = secondary;

    NSString *actionTitle = [self slotActionTitleForTheme:theme];
    UIButton *action = [UIButton buttonWithType:UIButtonTypeSystem];
    [action setTitle:actionTitle forState:UIControlStateNormal];
    action.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    action.titleLabel.adjustsFontForContentSizeCategory = YES;
    action.tintColor = accent;
    action.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    __weak typeof(self) weakSelf = self;
    [action addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        [weakSelf performSlotActionForMode:mode];
    }] forControlEvents:UIControlEventTouchUpInside];

    // The text doesn't take touches, so a tap on it reaches the card; the
    // action button sits outside the stack to keep its own.
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[headLabel, dots, name, kind]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentLeading;
    stack.spacing = 4.0;
    [stack setCustomSpacing:8.0 afterView:headLabel];
    [stack setCustomSpacing:8.0 afterView:dots];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.userInteractionEnabled = NO;
    action.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [card addSubview:action];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-14.0],
        [action.topAnchor constraintEqualToAnchor:stack.bottomAnchor constant:2.0],
        [action.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor],
        [action.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-14.0],
        [action.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-6.0],
    ]];

    // Card body: pick the slot (separate themes) or run its action (one theme).
    [card addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        if (separate) [weakSelf selectPreviewMode:mode];
        else [weakSelf performSlotActionForMode:mode];
    }] forControlEvents:UIControlEventTouchUpInside];

    card.isAccessibilityElement = YES;
    card.accessibilityLabel = [NSString stringWithFormat:@"%@ theme, %@", heading, name.text];
    card.accessibilityValue = kind.text;
    card.accessibilityTraits = UIAccessibilityTraitButton | (targeted ? UIAccessibilityTraitSelected : 0);
    card.accessibilityHint = separate ? @"Shows this appearance in the preview, and theme taps apply to it." : nil;
    card.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:actionTitle
        actionHandler:^BOOL(UIAccessibilityCustomAction *a) {
            [weakSelf performSlotActionForMode:mode];
            return YES;
        }]];
    return card;
}

- (UITableViewCell *)slotCardsCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    BOOL separate = [self store].separateThemesEnabled;
    NSMutableArray<UIView *> *cards = [NSMutableArray array];
    if (separate) {
        [cards addObject:[self slotCardForMode:ApolloThemeModeLight separate:YES]];
        [cards addObject:[self slotCardForMode:ApolloThemeModeDark separate:YES]];
    } else {
        [cards addObject:[self slotCardForMode:self.previewMode separate:NO]];
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:cards];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentFill;
    row.spacing = 10.0;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [row.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
        [row.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
    ]];
    return cell;
}

- (UITableViewCell *)separateThemesSwitchCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"Different Themes for Light and Dark";
    cell.textLabel.numberOfLines = 0;
    cell.imageView.image = [UIImage systemImageNamed:@"circle.lefthalf.filled"];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = [self store].separateThemesEnabled;
    [toggle addTarget:self action:@selector(separateThemesSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)separateThemesSwitchChanged:(UISwitch *)sender {
    ApolloLog(@"ThemeUI: separate light/dark themes -> %@", sender.on ? @"ON" : @"OFF");
    ApolloThemeStore *store = [self store];
    store.separateThemesEnabled = sender.on;
    // Turning it off can leave an Apollo theme as the one selection while the
    // donor theme still stands in for it; hand Apollo its theme back, as
    // deleting the active theme does. Never when the donor isn't in place:
    // Disable writes back the saved theme over the user's current one.
    NSString *appTheme = [NSUserDefaults.standardUserDefaults stringForKey:@"AppColorTheme"]
        ?: [ApolloGroupSuite() stringForKey:@"AppColorTheme"];
    if (!store.customThemeEnabled && [appTheme isEqualToString:[store runtimeDonorTheme]]) {
        ApolloThemeRuntimeDisable();
    } else {
        ApolloThemeRuntimeReload();
        ApolloThemeRuntimeInvalidate();
    }
    self.previewMode = CurrentAppearanceMode(self.traitCollection);
    self.previewModeChosen = NO;
    [self applyThemeTint];
    [self.tableView reloadData];
}

static UILabel *PreviewLabel(NSString *text, UIFontTextStyle style, UIFontWeight weight,
                             UIColor *color, ApolloThemeFont font) {
    UILabel *l = [[UILabel alloc] init];
    ApolloThemeRuntimeSetFontPinned(l, YES); // shows the PREVIEWED theme's font, not the active one's
    UIFont *base = [UIFont preferredFontForTextStyle:style];
    if (weight != UIFontWeightRegular) base = [UIFont systemFontOfSize:base.pointSize weight:weight];
    l.font = ApolloThemeFontApply(font, base);
    l.text = text;
    l.textColor = color;
    l.numberOfLines = 0;
    return l;
}

- (UITableViewCell *)listPreviewCell {
    ApolloThemeMode mode = self.previewMode;
    NSDictionary *theme = [self slotThemeForMode:mode];
    ApolloThemeFont font = ApolloThemeFontFromKey(theme[kApolloThemeFontKey]);
    UIColor *card = [self colorForToken:ApolloThemeTokenSecondaryBackground theme:theme mode:mode];
    UIColor *label = [self colorForToken:ApolloThemeTokenLabel theme:theme mode:mode];
    UIColor *secondary = [self colorForToken:ApolloThemeTokenSecondaryLabel theme:theme mode:mode];
    UIColor *accent = [self colorForToken:ApolloThemeTokenAccent theme:theme mode:mode];
    UIColor *separator = [self colorForToken:ApolloThemeTokenSeparator theme:theme mode:mode];
    UIColor *page = [self colorForToken:ApolloThemeTokenBackground theme:theme mode:mode];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = card;
    cell.contentView.backgroundColor = card;
    // System controls inside (the segmented toggle) match the previewed appearance.
    cell.overrideUserInterfaceStyle = mode == ApolloThemeModeDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;

    UIImageView *thumb = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"photo"]];
    thumb.contentMode = UIViewContentModeCenter;
    thumb.tintColor = secondary;
    thumb.backgroundColor = page;
    thumb.layer.cornerRadius = 8.0;
    thumb.clipsToBounds = YES;
    [thumb.widthAnchor constraintEqualToConstant:52.0].active = YES;
    [thumb.heightAnchor constraintEqualToConstant:52.0].active = YES;

    UILabel *title = PreviewLabel(@"Post titles use the theme's text color", UIFontTextStyleSubheadline,
                                  UIFontWeightSemibold, label, font);
    UILabel *meta = PreviewLabel(@"r/apolloreborn · 4h · u/TheBean31415", UIFontTextStyleFootnote,
                                 UIFontWeightRegular, secondary, font);
    UIStackView *titles = [[UIStackView alloc] initWithArrangedSubviews:@[title, meta]];
    titles.axis = UILayoutConstraintAxisVertical;
    titles.spacing = 3.0;
    UIStackView *post = [[UIStackView alloc] initWithArrangedSubviews:@[thumb, titles]];
    post.axis = UILayoutConstraintAxisHorizontal;
    post.alignment = UIStackViewAlignmentTop;
    post.spacing = 10.0;

    UIImageSymbolConfiguration *small = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote];
    UIImageView *up = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up" withConfiguration:small]];
    up.tintColor = accent;
    UILabel *score = PreviewLabel(@"1.2k", UIFontTextStyleFootnote, UIFontWeightSemibold, accent, font);
    UIImageView *bubble = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"bubble.left" withConfiguration:small]];
    bubble.tintColor = secondary;
    UILabel *comments = PreviewLabel(@"84", UIFontTextStyleFootnote, UIFontWeightRegular, secondary, font);
    UILabel *flair = PreviewLabel(@" Discussion ", UIFontTextStyleCaption1, UIFontWeightSemibold, accent, font);
    flair.backgroundColor = [accent colorWithAlphaComponent:0.16];
    flair.layer.cornerRadius = 5.0;
    flair.clipsToBounds = YES;
    UIView *spacer = [[UIView alloc] init];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[up, score, bubble, comments, spacer, flair]];
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.alignment = UIStackViewAlignmentCenter;
    actions.spacing = 5.0;
    [actions setCustomSpacing:14.0 afterView:score];

    UIView *rule = [[UIView alloc] init];
    rule.backgroundColor = separator;
    [rule.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;

    // Comment usernames draw in the text color, with the age in secondary text.
    UILabel *author = PreviewLabel(@"Winter121921", UIFontTextStyleFootnote, UIFontWeightMedium, label, font);
    NSMutableAttributedString *byline = [author.attributedText mutableCopy];
    [byline appendAttributedString:[[NSAttributedString alloc] initWithString:@" · 2h" attributes:@{
        NSFontAttributeName: ApolloThemeFontApply(font, [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]),
        NSForegroundColorAttributeName: secondary,
    }]];
    author.attributedText = byline;
    UILabel *reply = PreviewLabel(@"Comments read like this, with links in the accent color.",
                                  UIFontTextStyleSubheadline, UIFontWeightRegular, label, font);

    NSMutableArray<UIView *> *rows = [NSMutableArray arrayWithObjects:post, actions, rule, author, reply, nil];
    // One theme for both appearances: a toggle flips the preview. With separate
    // themes the slot cards above are the toggle.
    if (![self store].separateThemesEnabled && theme) {
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Light", @"Dark"]];
        seg.selectedSegmentIndex = mode == ApolloThemeModeDark ? 1 : 0;
        __weak typeof(self) weakSelf = self;
        [seg addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
            UISegmentedControl *control = (UISegmentedControl *)a.sender;
            [weakSelf selectPreviewMode:control.selectedSegmentIndex == 1 ? ApolloThemeModeDark : ApolloThemeModeLight];
        }] forControlEvents:UIControlEventValueChanged];
        seg.accessibilityLabel = @"Preview appearance";
        [rows addObject:seg];
    }
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    [stack setCustomSpacing:4.0 afterView:author];
    if (rows.count > 5) [stack setCustomSpacing:14.0 afterView:reply];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:stack];
    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14.0],
        [stack.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14.0],
    ]];
    cell.accessibilityElements = rows;
    return cell;
}

#pragma mark - Editor cells

- (UITableViewCell *)editorCellForIndexPath:(NSIndexPath *)ip {
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    NSString *modeKey = ApolloThemeModeKey(self.editingMode);
    NSDictionary *modeInput = theme[@"input"][modeKey];
    BOOL advancedEnabled = [self advancedOptionsEnabledForTheme:theme];

    switch (ip.section) {
        case ESName: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text = @"Name";
            cell.detailTextLabel.text = theme[@"name"];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        case ESVariant: {
            // Appearance (Light/Dark) only. The subtle/balanced/bold variant is
            // an AI-generation concept and is not user-editable here.
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"Appearance";
            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Light", @"Dark"]];
            seg.selectedSegmentIndex = self.editingMode;
            [seg addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = seg;
            return cell;
        }
        case ESColors:
        case ESAdvanced: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            NSInteger colorCount = (NSInteger)ApolloThemeDefaultInputKeys().count;
            if (ip.section == ESColors && ip.row == colorCount) {
                cell.textLabel.text = @"Gradient Background";
                cell.detailTextLabel.text = @"The page behind lists fades from Background at the top to a second color at the bottom.";
                cell.detailTextLabel.numberOfLines = 0;
                UISwitch *sw = [[UISwitch alloc] init];
                sw.on = [theme[kApolloThemeGradientBackgroundKey] boolValue];
                [sw addTarget:self action:@selector(gradientSwitchChanged:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                return cell;
            }
            if (ip.section == ESColors && ip.row == colorCount + 1) {
                BOOL custom = ApolloThemeGradientCustomEndRGB(theme, self.editingMode, NULL);
                uint32_t end = [self gradientEndRGBForEditingTheme];
                cell.textLabel.text = @"Gradient Color";
                cell.detailTextLabel.text = [NSString stringWithFormat:custom ? @"#%@" : @"Auto · #%@",
                                             ApolloThemeHexFromRGB(end)];
                cell.detailTextLabel.numberOfLines = 0;
                cell.imageView.image = GradientSwatchImage([self previewColorForToken:ApolloThemeTokenBackground],
                                                           ApolloThemeUIColorFromRGB(end), 29);
                UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Auto", @"Custom"]];
                seg.selectedSegmentIndex = custom ? 1 : 0;
                [seg addTarget:self action:@selector(gradientEndModeChanged:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = seg;
                return cell;
            }
            if (ip.section == ESAdvanced && ip.row == 0) {
                cell.textLabel.text = @"Advanced options";
                cell.detailTextLabel.text = @"Text and separator overrides";
                UISwitch *sw = [[UISwitch alloc] init];
                sw.on = advancedEnabled;
                [sw addTarget:self action:@selector(advancedOptionsSwitchChanged:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                return cell;
            }
            NSInteger advancedColorCount = (ip.section == ESAdvanced && advancedEnabled) ? (NSInteger)ApolloThemeAdvancedInputKeys().count : 0;
            if (ip.section == ESAdvanced && ip.row == 1 + advancedColorCount) {
                cell.textLabel.text = @"Colorize Vote Arrows";
                cell.detailTextLabel.text = @"Idle arrows use the accent color. A cast vote still shows Apollo's green/blue.";
                cell.detailTextLabel.numberOfLines = 0;
                UISwitch *sw = [[UISwitch alloc] init];
                sw.on = [theme[kApolloThemeVoteArrowsAccentKey] boolValue];
                [sw addTarget:self action:@selector(voteArrowsAccentSwitchChanged:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                return cell;
            }
            NSArray *keys = (ip.section == ESColors) ? ApolloThemeDefaultInputKeys() : ApolloThemeAdvancedInputKeys();
            NSString *key = (ip.section == ESColors) ? keys[ip.row] : keys[ip.row - 1];
            cell.textLabel.text = ApolloThemeInputDisplayName(key);
            id raw = modeInput[key];
            uint32_t rgb = 0;
            NSString *value = nil;
            if ([raw isKindOfClass:[NSString class]] && ApolloThemeParseHex(raw, &rgb)) {
                value = [@"#" stringByAppendingString:ApolloThemeHexFromRGB(rgb)];
                cell.imageView.image = SwatchImage(ApolloThemeUIColorFromRGB(rgb), 29);
            } else {
                value = @"Auto";
                cell.imageView.image = SwatchImage(nil, 29);
            }
            NSString *desc = ThemeInputDescription(key);
            cell.detailTextLabel.text = desc.length ? [NSString stringWithFormat:@"%@ · %@", value, desc] : value;
            cell.detailTextLabel.numberOfLines = 0;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        case ESFont: {
            ApolloThemeFontGridCell *cell = [[ApolloThemeFontGridCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            ApolloThemeFont current = ApolloThemeFontFromKey(theme[kApolloThemeFontKey]);
            UIColor *label = [self previewColorForToken:ApolloThemeTokenLabel] ?: UIColor.labelColor;
            UIColor *secondary = [self previewColorForToken:ApolloThemeTokenSecondaryLabel] ?: UIColor.secondaryLabelColor;
            UIColor *accent = [self previewColorForToken:ApolloThemeTokenAccent] ?: self.view.tintColor;
            UIColor *fillBase = [self previewColorForToken:ApolloThemeTokenTertiaryBackground] ?: UIColor.tertiarySystemGroupedBackgroundColor;
            UIColor *fill = [fillBase colorWithAlphaComponent:0.55];
            [cell configureCurrent:current label:label secondary:secondary accent:accent fill:fill];
            __weak typeof(self) weakSelf = self;
            cell.selectionHandler = ^(ApolloThemeFont font) {
                [weakSelf setThemeFont:font];
            };
            return cell;
        }
        case ESGenerate: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            ApolloThemeMode other = (self.editingMode == ApolloThemeModeLight) ? ApolloThemeModeDark : ApolloThemeModeLight;
            cell.textLabel.text = [NSString stringWithFormat:@"Generate %@ from %@",
                                   ApolloThemeModeKey(other), modeKey];
            cell.textLabel.textColor = self.view.tintColor;
            cell.imageView.image = [UIImage systemImageNamed:@"wand.and.stars"];
            return cell;
        }
        case ESPreview:
            return [self previewCellForRow:ip.row];
        case ESShare: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"Share…";
            cell.textLabel.textColor = self.view.tintColor;
            cell.imageView.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
            return cell;
        }
        case ESApply: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"Apply Theme";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = self.view.tintColor;
            return cell;
        }
        case ESDelete: {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"Delete Theme";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = UIColor.systemRedColor;
            return cell;
        }
    }
    return [[UITableViewCell alloc] init];
}

- (UITableViewCell *)previewCellForRow:(NSInteger)row {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    // Preview in the EDITING theme's font. Pin first: without it the runtime's
    // setFont: sink hook (and the invalidate-time refresh walk) would rewrite
    // these into the ACTIVE theme's design, which may be a different theme.
    ApolloThemeRuntimeSetFontPinned(cell.textLabel, YES);
    ApolloThemeRuntimeSetFontPinned(cell.detailTextLabel, YES);
    ApolloThemeFont font = ApolloThemeFontFromKey([[self store] themeWithID:self.editingThemeID][kApolloThemeFontKey]);
    cell.textLabel.font = ApolloThemeFontApply(font, cell.textLabel.font);
    cell.detailTextLabel.font = ApolloThemeFontApply(font, cell.detailTextLabel.font);
    UIColor *card = [self previewColorForToken:ApolloThemeTokenSecondaryBackground];
    UIColor *label = [self previewColorForToken:ApolloThemeTokenLabel];
    UIColor *secondary = [self previewColorForToken:ApolloThemeTokenSecondaryLabel];
    UIColor *accent = [self previewColorForToken:ApolloThemeTokenAccent];
    UIColor *sep = [self previewColorForToken:ApolloThemeTokenSeparator];
    cell.backgroundColor = card;
    cell.textLabel.textColor = label;
    cell.detailTextLabel.textColor = secondary;
    UIView *selBG = [[UIView alloc] init];
    selBG.backgroundColor = [self previewColorForToken:ApolloThemeTokenRowHighlight];
    cell.selectedBackgroundView = selBG;
    switch (row) {
        case 0:
            cell.textLabel.text = @"Post title goes here";
            cell.detailTextLabel.text = @"r/apollo · 3h · 142 points";
            cell.imageView.image = [[UIImage systemImageNamed:@"arrow.up"] imageWithTintColor:accent renderingMode:UIImageRenderingModeAlwaysOriginal];
            break;
        case 1:
            cell.textLabel.text = @"A comment with body text";
            cell.detailTextLabel.text = @"username · reply";
            cell.imageView.image = [[UIImage systemImageNamed:@"bubble.left"] imageWithTintColor:secondary renderingMode:UIImageRenderingModeAlwaysOriginal];
            break;
        case 2:
            cell.textLabel.text = @"Tinted link / button";
            cell.textLabel.textColor = accent;
            cell.detailTextLabel.text = nil;
            cell.imageView.image = [[UIImage systemImageNamed:@"link"] imageWithTintColor:accent renderingMode:UIImageRenderingModeAlwaysOriginal];
            break;
        default:
            cell.textLabel.text = @"Selected / tapped row";
            cell.detailTextLabel.text = nil;
            cell.backgroundColor = [self previewColorForToken:ApolloThemeTokenRowHighlight];
            cell.imageView.image = SwatchImage(sep, 22);
            break;
    }
    return cell;
}

// ===========================================================================
// Selection
// ===========================================================================

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.editingThemeID) { [self editorDidSelect:ip]; return; }
    [self listDidSelect:[self listKindPath:ip]];
}

- (void)listDidSelect:(NSIndexPath *)ip {
    if (ip.section == HSCurrent) {
        if ([self isRecoveryState] && ip.row == 1) {
            [[self store] clearCrashDisable];
            ApolloThemeRuntimeEnable();
            [self.tableView reloadData];
        } else if ([self isRecoveryState] && ip.row == 2) {
            ApolloThemeRuntimeDisable();
            [self.tableView reloadData];
        }
        return; // slot cards handle their own taps
    }
    // The switch, preview and appearance controls handle their own taps.
    if (ip.section == HSSeparate || ip.section == HSPreview || ip.section == HSAppearance) return;
    if (ip.section == HSBrowse) {
        if (ip.row == 0) {
            ApolloThemeGalleryViewController *gallery = [[ApolloThemeGalleryViewController alloc] init];
            [self.navigationController pushViewController:gallery animated:YES];
        } else {
            [self openApolloThemePicker];
        }
        return;
    }
    if (ip.section == HSMyThemes) {
        if ([self isEmptyStateRow:ip]) return;
        NSDictionary *theme = nil;
        if ([self isThemeIndexPath:ip themeOut:&theme]) {
            [self applyThemeIDToPreviewSlot:theme[@"id"]];
            return;
        }
        return;
    }
    // Comments Theme's menu button and the switches take their own taps.
    if (ip.section == HSOptions) return;
}

- (void)quickSwitchSwitchChanged:(UISwitch *)sw {
    ApolloThemeSetQuickSwitchEnabled(sw.isOn);
}

- (NSInteger)tableSectionForListKind:(NSInteger)kind {
    NSUInteger section = [[self listSectionKinds] indexOfObject:@(kind)];
    return section == NSNotFound ? NSNotFound : (NSInteger)section;
}

// Quick Switch exists only while Light or Dark is picked.
- (void)appAppearanceDidChange {
    if (self.editingThemeID) return;
    UITableView *tv = self.tableView;
    NSInteger section = [self tableSectionForListKind:HSAppearance];
    if (section == NSNotFound) return;
    NSInteger have = [tv numberOfRowsInSection:section];
    NSInteger want = ApolloThemeQuickSwitchAvailable() ? 2 : 1;
    if (have == want) return;
    if (self.frozenHeights) { [tv reloadData]; return; }
    NSArray<NSIndexPath *> *quickSwitch = @[[NSIndexPath indexPathForRow:1 inSection:section]];
    [tv performBatchUpdates:^{
        if (want > have) [tv insertRowsAtIndexPaths:quickSwitch withRowAnimation:UITableViewRowAnimationFade];
        else [tv deleteRowsAtIndexPaths:quickSwitch withRowAnimation:UITableViewRowAnimationFade];
        [self tableView:tv viewForFooterInSection:section]; // refills the footer
    } completion:nil];
}

- (void)darkModeSwitchChanged:(UISwitch *)sw {
    UITableView *tv = self.tableView;
    UIView *view = sw;
    while (view && ![view isKindOfClass:UITableViewCell.class]) view = view.superview;
    NSIndexPath *ip = view ? [tv indexPathForCell:(UITableViewCell *)view] : nil;
    NSArray<NSDictionary *> *before = [self darkModeRows];
    NSInteger index = ip.row - [self fixedOptionsRowCount];
    if (!ip || index < 0 || index >= (NSInteger)before.count) return;
    ApolloThemeSetDarkModeOption(before[index][@"title"], sw.isOn);
    self.darkModeOptions = nil;
    NSArray<NSDictionary *> *after = [self darkModeRows];
    // Pure Black adds or removes the rows that depend on it.
    NSArray<NSString *> *oldTitles = [before valueForKey:@"title"];
    NSArray<NSString *> *newTitles = [after valueForKey:@"title"];
    if ([oldTitles isEqualToArray:newTitles]) return;
    if (self.frozenHeights) { [tv reloadData]; return; }
    NSInteger first = [self fixedOptionsRowCount];
    NSMutableArray<NSIndexPath *> *deletes = [NSMutableArray array];
    NSMutableArray<NSIndexPath *> *inserts = [NSMutableArray array];
    [oldTitles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, __unused BOOL *stop) {
        if (![newTitles containsObject:title])
            [deletes addObject:[NSIndexPath indexPathForRow:first + (NSInteger)i inSection:ip.section]];
    }];
    [newTitles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, __unused BOOL *stop) {
        if (![oldTitles containsObject:title])
            [inserts addObject:[NSIndexPath indexPathForRow:first + (NSInteger)i inSection:ip.section]];
    }];
    [tv performBatchUpdates:^{
        [tv deleteRowsAtIndexPaths:deletes withRowAnimation:UITableViewRowAnimationFade];
        [tv insertRowsAtIndexPaths:inserts withRowAnimation:UITableViewRowAnimationFade];
    } completion:nil];
}

- (void)tintTabBarIconsSwitchChanged:(UISwitch *)sw {
    ApolloTabBarIconTintSetEnabled(sw.isOn);
}

- (void)accentNavigationButtonsSwitchChanged:(UISwitch *)sw {
    ApolloNavigationActionsSetAccentButtons(sw.isOn);
}

- (void)tableView:(UITableView *)tv accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)ip {
    if (self.editingThemeID) return;
    NSDictionary *theme = nil;
    if (![self isThemeIndexPath:[self listKindPath:ip] themeOut:&theme]) return;
    [self openEditorForThemeID:theme[@"id"]];
}

// Select + enable in one step (list tap, context menu, editor Apply).
- (void)applyThemeID:(NSString *)themeID {
    [self applyThemeID:themeID fromCell:nil];
}

// List tap: with separate themes, applies to the slot card that's selected.
- (void)applyThemeIDToPreviewSlot:(NSString *)themeID {
    ApolloThemeApplyTarget target = ApolloThemeApplyTargetBoth;
    if ([self store].separateThemesEnabled)
        target = self.previewMode == ApolloThemeModeDark ? ApolloThemeApplyTargetDark : ApolloThemeApplyTargetLight;
    [self applyThemeID:themeID target:target];
}

- (void)applyThemeID:(NSString *)themeID fromCell:(UITableViewCell *)cell {
    ApolloThemeStore *store = [self store];
    if (!store.separateThemesEnabled) {
        [self applyThemeID:themeID target:ApolloThemeApplyTargetBoth];
        return;
    }

    NSDictionary *theme = [store themeWithID:themeID];
    NSString *name = [theme[@"name"] isKindOfClass:NSString.class] ? theme[@"name"] : @"Theme";
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Apply “%@”", name]
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Light Mode" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetLight];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Dark Mode" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetDark];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Both Modes" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetBoth];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = cell
        ? [cell convertRect:cell.bounds toView:self.view]
        : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)applyThemeID:(NSString *)themeID target:(ApolloThemeApplyTarget)target {
    ApolloLog(@"ThemeUI: applying theme %@", themeID);
    ApolloThemeStore *store = [self store];
    [store selectCustomTheme:themeID forTarget:target];
    if ([store runtimeDisabledDueToCrash]) [store clearCrashDisable];
    ApolloThemeRuntimeEnable();
    UINotificationFeedbackGenerator *fb = [[UINotificationFeedbackGenerator alloc] init];
    [fb notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self applyThemeTint];
    [self.tableView reloadData];
}

// Long-press menu: everything you can do to a theme, in one place.
- (UIContextMenuConfiguration *)tableView:(UITableView *)tv
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)point {
    if (self.editingThemeID || self.reorderActive || [self isReorderZonePoint:point indexPath:NULL]) return nil;
    NSDictionary *theme = nil;
    if (![self isThemeIndexPath:[self listKindPath:ip] themeOut:&theme]) return nil;
    NSString *themeID = theme[@"id"];
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        UIMenuElement *apply = [UIAction actionWithTitle:@"Apply" image:[UIImage systemImageNamed:@"checkmark.circle"]
                                               identifier:nil handler:^(UIAction *a) { [weakSelf applyThemeID:themeID]; }];
        if ([weakSelf store].separateThemesEnabled) {
            UIAction *light = [UIAction actionWithTitle:@"Light Mode" image:[UIImage systemImageNamed:@"sun.max"]
                                             identifier:nil handler:^(UIAction *a) {
                [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetLight];
            }];
            UIAction *dark = [UIAction actionWithTitle:@"Dark Mode" image:[UIImage systemImageNamed:@"moon"]
                                            identifier:nil handler:^(UIAction *a) {
                [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetDark];
            }];
            UIAction *both = [UIAction actionWithTitle:@"Both Modes" image:[UIImage systemImageNamed:@"circle.lefthalf.filled"]
                                            identifier:nil handler:^(UIAction *a) {
                [weakSelf applyThemeID:themeID target:ApolloThemeApplyTargetBoth];
            }];
            apply = [UIMenu menuWithTitle:@"Apply" image:[UIImage systemImageNamed:@"checkmark.circle"]
                               identifier:nil options:0 children:@[light, dark, both]];
        }
        UIAction *edit = [UIAction actionWithTitle:@"Edit" image:[UIImage systemImageNamed:@"slider.horizontal.3"]
                                         identifier:nil handler:^(UIAction *a) { [weakSelf openEditorForThemeID:themeID]; }];
        UIAction *rename = [UIAction actionWithTitle:@"Rename" image:[UIImage systemImageNamed:@"pencil"]
                                           identifier:nil handler:^(UIAction *a) { [weakSelf renameThemeIDFromList:themeID]; }];
        UIAction *dup = [UIAction actionWithTitle:@"Duplicate" image:[UIImage systemImageNamed:@"plus.square.on.square"]
                                        identifier:nil handler:^(UIAction *a) {
            [[weakSelf store] duplicateTheme:themeID];
            [weakSelf.tableView reloadData];
        }];
        UIAction *export = [UIAction actionWithTitle:@"Export" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                           identifier:nil handler:^(UIAction *a) {
            NSDictionary *fresh = [[weakSelf store] themeWithID:themeID];
            if (fresh) [weakSelf exportTheme:fresh];
        }];
        UIAction *del = [UIAction actionWithTitle:@"Delete" image:[UIImage systemImageNamed:@"trash"]
                                        identifier:nil handler:^(UIAction *a) { [weakSelf confirmDeleteThemeIDIfNeeded:themeID]; }];
        del.attributes = UIMenuElementAttributesDestructive;
        return [UIMenu menuWithTitle:@"" children:@[apply, edit, rename, dup, export, del]];
    }];
}

- (void)renameThemeIDFromList:(NSString *)themeID {
    NSDictionary *theme = [[self store] themeWithID:themeID];
    if (!theme) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename Theme"
                                                                 message:nil
                                                          preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = theme[@"name"]; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[self store] renameTheme:themeID to:alert.textFields.firstObject.text];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)editorDidSelect:(NSIndexPath *)ip {
    switch (ip.section) {
        case ESName: [self renameTapped]; break;
        case ESColors: {
            NSInteger colorCount = (NSInteger)ApolloThemeDefaultInputKeys().count;
            if (ip.row < colorCount) [self beginPickingInputKey:ApolloThemeDefaultInputKeys()[ip.row]];
            else if (ip.row == colorCount + 1) [self beginPickingGradientEnd];
            break; // the Gradient Background switch handles its own taps
        }
        case ESAdvanced: {
            BOOL advancedEnabled = [self advancedOptionsEnabledForTheme:[[self store] themeWithID:self.editingThemeID]];
            NSInteger advancedColorCount = advancedEnabled ? (NSInteger)ApolloThemeAdvancedInputKeys().count : 0;
            if (ip.row == 0) {
                [self setAdvancedOptionsEnabled:!advancedEnabled];
            } else if (ip.row == 1 + advancedColorCount) {
                // Switch row — its own target/action handles taps on the switch.
            } else {
                [self beginPickingInputKey:ApolloThemeAdvancedInputKeys()[ip.row - 1]];
            }
            break;
        }
        case ESFont: break;
        case ESGenerate: [self generateOppositeMode]; break;
        case ESShare: [self shareOptionsFromIndexPath:ip]; break;
        case ESApply: [self applyTheme]; break;
        case ESDelete: [self confirmDeleteFromEditor]; break;
    }
}

- (void)confirmDeleteFromEditor {
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Delete Theme"
                                                              message:[NSString stringWithFormat:@"Delete “%@”? This can’t be undone.", theme[@"name"] ?: @"this theme"]
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self deleteThemeAndRefresh:self.editingThemeID];
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// ===========================================================================
// List actions
// ===========================================================================

- (void)enableSwitchChanged:(UISwitch *)sw {
    ApolloLog(@"ThemeUI: enable switch -> %@", sw.on ? @"ON" : @"OFF");
    ApolloThemeStore *store = [self store];
    if (sw.on) {
        if ([store runtimeDisabledDueToCrash]) [store clearCrashDisable];
        if ([store allThemes].count == 0) {
            ApolloLog(@"ThemeUI: no themes yet — creating starter before enable");
            [store createThemeNamed:@"My Theme"
                               input:nil
                             variant:ApolloThemeVariantBalanced
              advancedOptionsEnabled:NO
                           generation:nil];
        }
        ApolloThemeRuntimeEnable();
    } else {
        ApolloThemeRuntimeDisable();
    }
    [self.tableView reloadData];
    ApolloLog(@"ThemeUI: enable switch handled");
}

- (void)openApolloThemePicker {
    if (!ApolloThemeOpenNativeThemePickerFromHub(self)) {
        [self showError:@"Apollo's theme picker isn't available from here. Go back and reopen Appearance."];
    }
}

// Copy & Edit from a slot card: fork the gallery theme in that slot.
- (void)customizeGalleryThemeForMode:(ApolloThemeMode)mode {
    ApolloThemeStore *store = [self store];
    NSDictionary *theme = [self slotThemeForMode:mode];
    if (![self isGalleryTheme:theme]) return;
    NSString *themeIDString = [theme[@"id"] isKindOfClass:NSString.class] ? theme[@"id"] : @"";
    NSString *slug = [themeIDString hasPrefix:@"gallery:"] ? [themeIDString substringFromIndex:8] : nil;
    NSDictionary *generation = slug.length ? @{ @"source": @"gallery", @"slug": slug } : @{ @"source": @"gallery" };
    NSString *themeID = [store createThemeNamed:theme[@"name"]
                                          input:theme[@"input"]
                                        variant:ApolloThemeVariantFromKey(theme[@"variant"])
                         advancedOptionsEnabled:[theme[kApolloThemeAdvancedOptionsEnabledKey] boolValue]
                                     generation:generation];
    if (store.separateThemesEnabled) {
        // The fork replaces the gallery theme in every slot that used it.
        BOOL light = slug.length && [store isGallerySlug:slug selectedForMode:ApolloThemeModeLight];
        BOOL dark = slug.length && [store isGallerySlug:slug selectedForMode:ApolloThemeModeDark];
        if (light) [store selectCustomTheme:themeID forTarget:ApolloThemeApplyTargetLight];
        if (dark) [store selectCustomTheme:themeID forTarget:ApolloThemeApplyTargetDark];
        if (!light && !dark)
            [store selectCustomTheme:themeID forTarget:mode == ApolloThemeModeDark ? ApolloThemeApplyTargetDark
                                                                                   : ApolloThemeApplyTargetLight];
    } else {
        [store selectCustomTheme:themeID];
    }
    if (store.runtimeDisabledDueToCrash) [store clearCrashDisable];
    ApolloThemeRuntimeEnable();
    [self.tableView reloadData];
    [self openEditorForThemeID:themeID];
}

- (void)newThemeTapped {
    ApolloLog(@"ThemeUI: New Theme tapped");
    ApolloThemeStore *store = [self store];
    NSString *newID = [store createThemeNamed:@"My Theme"
                                         input:nil
                                       variant:ApolloThemeVariantBalanced
                        advancedOptionsEnabled:NO
                                    generation:nil];
    [self.tableView reloadData];
    ApolloLog(@"ThemeUI: New Theme created id=%@ — opening editor", newID);
    [self openEditorForThemeID:newID];
}

- (void)openEditorForThemeID:(NSString *)themeID {
    ApolloLog(@"ThemeUI: opening editor for theme %@", themeID);
    ApolloThemeManagerViewController *editor = [[ApolloThemeManagerViewController alloc] initEditorForThemeID:themeID];
    [self.navigationController pushViewController:editor animated:YES];
}

// Deleting can reassign the active pointer (if the deleted theme was active)
// or hand control back to Apollo themes entirely. The enabled->disabled
// transition MUST go through ApolloThemeRuntimeDisable(): it restores the
// hijacked donor AppColorTheme slot and repaints live. Just skipping the
// reload (the old behaviour) left the deleted theme's colours on screen until
// a force-quit, after which the app came back showing the DONOR Apollo theme
// — issue #742's "switched to an unexpected theme (e.g. Outrun)".
- (void)deleteThemeAndRefresh:(NSString *)themeID {
    BOOL wasEnabled = [self store].customThemeEnabled;
    [[self store] deleteTheme:themeID];
    if ([self store].customThemeEnabled) {
        ApolloThemeRuntimeReload();
        ApolloThemeRuntimeInvalidate();
    } else if (wasEnabled) {
        ApolloThemeRuntimeDisable();
    }
    [self.tableView reloadData];
}

// Destructive deletion always confirms (issue #742) — inactive themes used to
// vanish on a bare swipe. The active-theme message states the actual outcome.
- (void)confirmDeleteThemeIDIfNeeded:(NSString *)themeID {
    ApolloThemeStore *store = [self store];
    BOOL active = store.customThemeEnabled &&
        ([store isCustomThemeID:themeID selectedForMode:ApolloThemeModeLight] ||
         [store isCustomThemeID:themeID selectedForMode:ApolloThemeModeDark]);

    NSDictionary *theme = [store themeWithID:themeID];
    NSString *name = [theme[@"name"] isKindOfClass:NSString.class] ? theme[@"name"] : @"this theme";
    NSString *message = active
        ? [NSString stringWithFormat:@"“%@” is currently active. Deleting it will switch back to Apollo themes.", name]
        : [NSString stringWithFormat:@"Delete “%@”? This can’t be undone.", name];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:(active ? @"Delete active theme?" : @"Delete Theme")
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self deleteThemeAndRefresh:themeID];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editingThemeID || style != UITableViewCellEditingStyleDelete) return;
    NSDictionary *theme = nil;
    if (![self isThemeIndexPath:[self listKindPath:ip] themeOut:&theme]) return;
    [self confirmDeleteThemeIDIfNeeded:theme[@"id"]];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return !self.editingThemeID && [self isThemeIndexPath:[self listKindPath:ip] themeOut:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editingThemeID || self.reorderActive) return nil;
    NSDictionary *theme = nil;
    if (![self isThemeIndexPath:[self listKindPath:ip] themeOut:&theme]) return nil;
    UIContextualAction *dup = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Duplicate" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[self store] duplicateTheme:theme[@"id"]];
            [self.tableView reloadData];
            done(YES);
        }];
    UIContextualAction *exp = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Export" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [self exportTheme:theme]; done(YES);
        }];
    exp.backgroundColor = UIColor.systemBlueColor;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Delete" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            NSString *themeID = theme[@"id"];
            ApolloThemeStore *store = [self store];
            BOOL active = store.customThemeEnabled &&
                ([store isCustomThemeID:themeID selectedForMode:ApolloThemeModeLight] ||
                 [store isCustomThemeID:themeID selectedForMode:ApolloThemeModeDark]);
            if (!active) {
                [self deleteThemeAndRefresh:themeID];
                done(YES);
                return;
            }
            done(NO);
            [self confirmDeleteThemeIDIfNeeded:themeID];
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del, exp, dup]];
}

// ===========================================================================
// Editor actions
// ===========================================================================

- (void)modeChanged:(UISegmentedControl *)seg {
    self.editingMode = (ApolloThemeMode)seg.selectedSegmentIndex;
    [self.tableView reloadData];
}

- (void)renameTapped {
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rename Theme"
                                                                 message:nil
                                                          preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = theme[@"name"]; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields.firstObject.text;
        [[self store] renameTheme:self.editingThemeID to:name];
        self.title = [[self store] themeWithID:self.editingThemeID][@"name"];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)beginPickingInputKey:(NSString *)key {
    self.pickingInputKey = key;
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    id raw = theme[@"input"][ApolloThemeModeKey(self.editingMode)][key];
    uint32_t rgb = 0;
    UIColor *start = ([raw isKindOfClass:[NSString class]] && ApolloThemeParseHex(raw, &rgb))
        ? ApolloThemeUIColorFromRGB(rgb) : UIColor.systemGray3Color;
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.delegate = self;
    picker.selectedColor = start;
    picker.supportsAlpha = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (BOOL)gradientEnabledForEditingTheme {
    return [[[self store] themeWithID:self.editingThemeID][kApolloThemeGradientBackgroundKey] boolValue];
}

// The end color the editing appearance uses: its custom color, or the
// automatic one from the colors being edited.
- (uint32_t)gradientEndRGBForEditingTheme {
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    uint32_t rgb = 0;
    if (ApolloThemeGradientCustomEndRGB(theme, self.editingMode, &rgb)) return rgb;
    return ApolloThemeGradientAutoEndRGB([self.previewCompiled rgbForToken:ApolloThemeTokenBackground mode:self.editingMode],
                                         [self.previewCompiled rgbForToken:ApolloThemeTokenAccent mode:self.editingMode]);
}

- (void)gradientSwitchChanged:(UISwitch *)sw {
    if (!sw) return;
    [[self store] setGradientBackground:sw.on themeID:self.editingThemeID];
    [self maybeLiveReload];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ESColors] withRowAnimation:UITableViewRowAnimationAutomatic];
}

// Auto drops this appearance's custom color. Custom opens the picker on the
// current color; closing the picker keeps whatever it shows.
- (void)gradientEndModeChanged:(UISegmentedControl *)seg {
    if (seg.selectedSegmentIndex == 0) {
        [[self store] setGradientEndHex:nil mode:self.editingMode themeID:self.editingThemeID];
        [self maybeLiveReload];
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ESColors] withRowAnimation:UITableViewRowAnimationNone];
    } else {
        [self beginPickingGradientEnd];
    }
}

- (void)beginPickingGradientEnd {
    self.pickingInputKey = kGradientEndPickKey;
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.delegate = self;
    picker.selectedColor = ApolloThemeUIColorFromRGB([self gradientEndRGBForEditingTheme]);
    picker.supportsAlpha = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (BOOL)advancedOptionsEnabledForTheme:(NSDictionary *)theme {
    return [theme[kApolloThemeAdvancedOptionsEnabledKey] boolValue];
}

// Flips the flag only — the theme's stored input is never touched here.
// While off, the Compiler ignores any stored text/mutedText/separator
// overrides (auto-deriving those tokens instead); turning Advanced back on
// makes the compiler see them again, exactly as the user left them.
- (void)setAdvancedOptionsEnabled:(BOOL)enabled {
    ApolloThemeStore *store = [self store];
    [store updateTheme:self.editingThemeID mutations:^(NSMutableDictionary *t) {
        t[kApolloThemeAdvancedOptionsEnabledKey] = @(enabled);
    }];
    [self recompilePreview];
    [self maybeLiveReload];
    [self.tableView reloadData];
}

- (void)advancedOptionsSwitchChanged:(UISwitch *)sw {
    if (!sw) return;
    [self setAdvancedOptionsEnabled:sw.on];
}

// Independent of "Advanced options" — not a colour override, so it isn't
// stripped when Advanced is off. See ApolloThemeRuntime.xm's DualStateButtonNode
// sink for what this actually recolors.
- (void)voteArrowsAccentSwitchChanged:(UISwitch *)sw {
    if (!sw) return;
    ApolloThemeStore *store = [self store];
    [store updateTheme:self.editingThemeID mutations:^(NSMutableDictionary *t) {
        t[kApolloThemeVoteArrowsAccentKey] = @(sw.on);
    }];
    [self maybeLiveReload];
}

- (void)setThemeFont:(ApolloThemeFont)font {
    [[self store] setFont:font themeID:self.editingThemeID];
    // Colours are untouched, so no recompilePreview. If this theme is the live
    // one, maybeLiveReload makes the runtime re-read the font and Invalidate's
    // font-refresh walk re-derives everything already on screen.
    [self maybeLiveReload];
    NSMutableIndexSet *sections = [NSMutableIndexSet indexSetWithIndex:ESFont];
    [sections addIndex:ESPreview];
    [self.tableView reloadSections:sections withRowAnimation:UITableViewRowAnimationNone];
}

- (void)saveColor:(UIColor *)color forCurrentKey:(BOOL)clear {
    if (!self.pickingInputKey) return;
    if ([self.pickingInputKey isEqualToString:kGradientEndPickKey]) {
        NSString *hex = (clear || !color) ? nil : ApolloThemeHexFromRGB(ApolloThemeRGBFromUIColor(color));
        [[self store] setGradientEndHex:hex mode:self.editingMode themeID:self.editingThemeID];
        [self maybeLiveReload];
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ESColors] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    NSString *hex = (clear || !color) ? nil : ApolloThemeHexFromRGB(ApolloThemeRGBFromUIColor(color));
    [[self store] setInputHex:hex forKey:self.pickingInputKey mode:self.editingMode themeID:self.editingThemeID];
    [self recompilePreview];
    [self maybeLiveReload];
    [self applyThemeTint];
    [self.tableView reloadData];
}

- (void)generateOppositeMode {
    ApolloThemeMode other = (self.editingMode == ApolloThemeModeLight) ? ApolloThemeModeDark : ApolloThemeModeLight;
    [[self store] generateMode:other fromMode:self.editingMode themeID:self.editingThemeID];
    [self recompilePreview];
    [self maybeLiveReload];
    UINotificationFeedbackGenerator *fb = [[UINotificationFeedbackGenerator alloc] init];
    [fb notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self.tableView reloadData];
}

- (void)applyTheme {
    ApolloLog(@"ThemeUI: Apply tapped for theme %@", self.editingThemeID);
    [self applyThemeID:self.editingThemeID];
    [self.navigationController popViewControllerAnimated:YES];
}

// Re-apply live if this theme is the active, enabled one.
- (void)maybeLiveReload {
    ApolloThemeStore *store = [self store];
    if (store.customThemeEnabled &&
        ([store isCustomThemeID:self.editingThemeID selectedForMode:ApolloThemeModeLight] ||
         [store isCustomThemeID:self.editingThemeID selectedForMode:ApolloThemeModeDark])) {
        ApolloThemeRuntimeReload();
        ApolloThemeRuntimeInvalidate();
    }
}

// ===========================================================================
// UIColorPickerViewControllerDelegate
// ===========================================================================

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    [self saveColor:picker.selectedColor forCurrentKey:NO];
    self.pickingInputKey = nil;
}

// Live-preview discrete picks (grid taps, hex entry) as they happen; skip the
// continuous drag stream so the store/runtime aren't thrashed per-frame.
// didFinish commits the final colour either way.
- (void)colorPickerViewController:(UIColorPickerViewController *)picker
                   didSelectColor:(UIColor *)color
                     continuously:(BOOL)continuously API_AVAILABLE(ios(15.0)) {
    if (!continuously) [self saveColor:color forCurrentKey:NO];
}

// ===========================================================================
// Import / export
// ===========================================================================

// "+" in the navigation bar (on the closed Duo, UIKit puts it on the rail
// under Back). Import lists its three routes: a .json export file, a shared
// theme-card image (QR), or a live camera scan of someone else's card.
- (UIMenu *)addThemeMenu {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    if (self.aiRowVisible) {
        [items addObject:[UIAction actionWithTitle:@"Generate with AI" image:[UIImage systemImageNamed:@"sparkles"]
                                        identifier:nil handler:^(UIAction *a) {
            [weakSelf presentAIThemePromptSheetWithInitialPrompt:nil];
        }]];
    }
    [items addObject:[UIAction actionWithTitle:@"Blank Theme" image:[UIImage systemImageNamed:@"plus.circle"]
                                    identifier:nil handler:^(UIAction *a) { [weakSelf newThemeTapped]; }]];
    UIMenu *import = [UIMenu menuWithTitle:@"Import" image:[UIImage systemImageNamed:@"square.and.arrow.down"]
                                identifier:nil options:0 children:@[
        [UIAction actionWithTitle:@"From File" image:[UIImage systemImageNamed:@"doc"]
                       identifier:nil handler:^(UIAction *a) { [weakSelf presentImportDocumentPicker]; }],
        [UIAction actionWithTitle:@"From Photo" image:[UIImage systemImageNamed:@"photo"]
                       identifier:nil handler:^(UIAction *a) { [weakSelf presentImageImportPicker]; }],
        [UIAction actionWithTitle:@"Scan with Camera" image:[UIImage systemImageNamed:@"qrcode.viewfinder"]
                       identifier:nil handler:^(UIAction *a) { [weakSelf presentThemeQRScanner]; }],
    ]];
    [items addObject:import];
    return [UIMenu menuWithTitle:@"" children:items];
}

- (void)presentImportDocumentPicker {
    // Widened beyond JSON: theme-card images import here too, and sideloaded
    // installs often see .json tagged as public.data / dyn.* types.
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (UTType *t in @[UTTypeJSON ?: [UTType typeWithIdentifier:@"public.json"],
                        UTTypeImage, UTTypePlainText, UTTypeData, UTTypeItem]) {
        if (t) [types addObject:t];
    }
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    // Defer past the picker's own dismissal animation — a result alert presented
    // while the picker is still animating out is silently dropped on device.
    dispatch_async(dispatch_get_main_queue(), ^{ [self importThemeFromPickedURL:url]; });
}

- (void)importThemeFromPickedURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    // Theme-card images are legitimately multi-MB; only the strict JSON cap
    // applies on the JSON branch below.
    static const unsigned long long kMaxImportFileBytes = 40ull * 1024 * 1024;
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    if (size && size.unsignedLongLongValue > kMaxImportFileBytes) {
        if (scoped) [url stopAccessingSecurityScopedResource];
        [self showError:@"That file is too large to be a theme."];
        return;
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!data.length) { [self showError:@"Couldn't read that file."]; return; }

    // Sniff by content, not declared type: anything that decodes as an image
    // goes down the QR route.
    UIImage *image = [UIImage imageWithData:data];
    if (image) { [self importFromCardImage:image]; return; }
    if (data.length > [ApolloThemeStore maxImportBytes]) {
        [self showError:@"That file is too large to be a theme."];
        return;
    }
    NSString *err = nil;
    NSDictionary *parsed = [[self store] parseImportData:data error:&err];
    if (!parsed) { [self showError:err ?: @"Couldn't read that theme."]; return; }
    [self confirmImport:parsed];
}

// Decode a picked/photographed theme card off-main (Vision on a full-res photo
// can take a beat), then confirm on main.
- (void)importFromCardImage:(UIImage *)image {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *parsed = ApolloThemeShareDecodeImage(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!parsed) {
                [self showError:@"This image doesn't contain an Apollo theme code. Import the original shared theme image (screenshots of it work too, as long as the QR code is visible)."];
                return;
            }
            [self confirmImport:parsed];
        });
    });
}

- (void)presentImageImportPicker {
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    PHPickerResult *result = results.firstObject;
    // Do everything from the dismissal completion — an alert (or a fast decode's
    // confirm) presented while the sheet is still animating out is dropped.
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!result) return; // cancelled
        NSItemProvider *provider = result.itemProvider;
        if (![provider canLoadObjectOfClass:[UIImage class]]) {
            [self showError:@"Couldn't read that image."];
            return;
        }
        [provider loadObjectOfClass:[UIImage class] completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
            UIImage *image = [object isKindOfClass:[UIImage class]] ? (UIImage *)object : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!image) { [self showError:@"Couldn't read that image."]; return; }
                [self importFromCardImage:image];
            });
        }];
    }];
}

- (void)presentThemeQRScanner {
    ApolloThemeQRScanViewController *scanner = [[ApolloThemeQRScanViewController alloc] init];
    scanner.modalPresentationStyle = UIModalPresentationFullScreen;
    __weak typeof(self) weakSelf = self;
    scanner.onScan = ^(NSDictionary *parsed) { [weakSelf confirmImport:parsed]; };
    [self presentViewController:scanner animated:YES completion:nil];
}

- (void)confirmImport:(NSDictionary *)parsed {
    NSString *msg = [NSString stringWithFormat:@"Import \"%@\" (%@) as a new theme?",
                     parsed[@"name"], [parsed[@"variant"] capitalizedString]];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Import Theme"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Import" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *newID = [[self store] importParsedTheme:parsed];
        // Importing makes the new theme active — if custom theming is live,
        // reload so the app doesn't keep the previous theme's colours.
        if ([self store].customThemeEnabled) {
            ApolloThemeRuntimeReload();
            ApolloThemeRuntimeInvalidate();
        }
        [self.tableView reloadData];
        [self openEditorForThemeID:newID];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// ---------------------------------------------------------------------------
// Share (editor "Share…" row) — image card or .json file
// ---------------------------------------------------------------------------

- (void)shareOptionsFromIndexPath:(NSIndexPath *)ip {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Share Theme"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"As Image…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self shareThemeAsImageFromIndexPath:ip];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"As Theme File…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self shareThemeFile:[[self store] themeWithID:self.editingThemeID]
                    fromView:[self.tableView cellForRowAtIndexPath:ip]];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIView *anchor = [self.tableView cellForRowAtIndexPath:ip] ?: self.view;
    sheet.popoverPresentationController.sourceView = anchor;
    sheet.popoverPresentationController.sourceRect = anchor.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)shareThemeAsImageFromIndexPath:(NSIndexPath *)ip {
    NSDictionary *theme = [[self store] themeWithID:self.editingThemeID];
    UIImage *card = ApolloThemeShareRenderCard(theme, self.editingMode);
    if (!card) { [self showError:@"Couldn't render a share image for this theme."]; return; }
    ApolloThemeCardActivityItem *item = [[ApolloThemeCardActivityItem alloc] init];
    item.image = card;
    item.title = ([theme[@"name"] isKindOfClass:[NSString class]] && [theme[@"name"] length])
        ? [theme[@"name"] stringByAppendingString:@" — Apollo theme"] : @"Apollo theme";
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[item] applicationActivities:nil];
    UIView *anchor = [self.tableView cellForRowAtIndexPath:ip] ?: self.view;
    av.popoverPresentationController.sourceView = anchor;
    av.popoverPresentationController.sourceRect = anchor.bounds;
    [self presentViewController:av animated:YES completion:nil];
}

// Write the theme's portable .json to temp and share it (Save to Files /
// Messages / Mail…). Anchored to `anchor`, falling back to view-centre.
- (void)shareThemeFile:(NSDictionary *)theme fromView:(UIView *)anchor {
    NSData *data = [[self store] exportDataForTheme:theme];
    if (!data) { [self showError:@"Couldn't export that theme."]; return; }
    NSString *name = [[self store] exportFilenameForName:theme[@"name"]];
    NSURL *tmp = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:name isDirectory:NO];
    if (![data writeToURL:tmp atomically:YES]) { [self showError:@"Couldn't export that theme."]; return; }
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[tmp] applicationActivities:nil];
    UIView *src = anchor ?: self.view;
    av.popoverPresentationController.sourceView = src;
    av.popoverPresentationController.sourceRect = anchor ? src.bounds
        : CGRectMake(src.bounds.size.width / 2, src.bounds.size.height / 2, 1, 1);
    [self presentViewController:av animated:YES completion:nil];
}

// The list's Export swipe action shares the .json file (anchored to view-centre).
- (void)exportTheme:(NSDictionary *)theme {
    [self shareThemeFile:theme fromView:nil];
}

- (void)showError:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Theme"
                                                             message:message
                                                      preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                 message:message
                                                          preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// ===========================================================================
// AI theme generation
// ===========================================================================

// ApolloThemeAI produces a "generation set": {originalPrompt, name,
// shortDescription, themeJSON, variants:[{intensity, colors}, ...]}. A
// variant's `colors` is a flat "key.mode" -> hex dict keyed on
// ApolloThemeInputKeys() — the same shape the v2 Store persists, just nested
// differently. Converts directly, no role-name translation needed.
- (NSDictionary *)v2InputFromAIColors:(NSDictionary<NSString *, NSString *> *)colors {
    NSMutableDictionary *input = [NSMutableDictionary dictionary];
    for (NSString *mode in @[@"light", @"dark"]) {
        NSMutableDictionary *modeInput = [NSMutableDictionary dictionary];
        for (NSString *key in ApolloThemeInputKeys()) {
            NSString *hex = colors[[NSString stringWithFormat:@"%@.%@", key, mode]];
            if (hex.length) modeInput[key] = hex;
        }
        input[mode] = modeInput;
    }
    return input;
}

- (nullable NSDictionary *)variantNamed:(NSString *)intensity inThemeSet:(NSDictionary *)themeSet {
    for (NSDictionary *v in themeSet[@"variants"]) {
        if ([v[@"intensity"] isEqualToString:intensity]) return v;
    }
    return nil;
}

- (void)presentAIThemePromptSheetWithInitialPrompt:(NSString *)initialPrompt {
    if (!ApolloThemeAIIsAvailable()) {
        [self presentAlertWithTitle:@"AI Theme Generation Unavailable"
                             message:ApolloThemeAIUnavailableMessage()];
        return;
    }
    ApolloThemeAIPrewarm(); // session builds while the user types the prompt
    ApolloThemeGenerateSheetViewController *sheet = [[ApolloThemeGenerateSheetViewController alloc] init];
    sheet.accentColor = [self themeAccentColor];
    sheet.initialPrompt = initialPrompt;
    __weak typeof(self) weakSelf = self;
    sheet.onGenerate = ^(NSString *prompt) { [weakSelf generateAIThemeFromPrompt:prompt]; };
    [self presentViewController:sheet animated:YES completion:nil];
}

// UIColors for a generation set's three seed hexes (tints the overlay orb so a
// refine "thinks" in the colours of the theme being adjusted). nil when absent.
- (NSArray<UIColor *> *)orbColorsFromThemeSet:(NSDictionary *)themeSet {
    NSDictionary *seeds = [themeSet[@"seeds"] isKindOfClass:NSDictionary.class] ? themeSet[@"seeds"] : nil;
    if (!seeds) return nil;
    NSMutableArray<UIColor *> *colors = [NSMutableArray array];
    for (NSString *key in @[@"accent", @"primary", @"secondary"]) {
        uint32_t rgb;
        if ([seeds[key] isKindOfClass:NSString.class] && ApolloThemeParseHex(seeds[key], &rgb)) {
            [colors addObject:ApolloThemeUIColorFromRGB(rgb)];
        }
    }
    return colors.count ? colors : nil;
}

- (ApolloThemeGenerationOverlayView *)presentGenerationOverlayWithHeadline:(NSString *)headline
                                                               statusLines:(NSArray<NSString *> *)lines
                                                                 orbColors:(NSArray<UIColor *> *)orbColors {
    ApolloThemeGenerationOverlayView *overlay =
        [ApolloThemeGenerationOverlayView overlayWithHeadline:headline
                                                  statusLines:lines
                                                    orbColors:orbColors
                                                     onCancel:^{ ApolloThemeAICancel(); }];
    // Window-level (covers nav + tab bars) so the results sheet can be
    // presented UNDERNEATH it and revealed by the overlay's fade-away.
    [overlay presentInView:self.view.window ?: self.navigationController.view ?: self.view];
    return overlay;
}

// Shared completion plumbing. On success the results sheet is presented
// FIRST, underneath the still-running shader, and the overlay then fades/
// zooms away to reveal it. Cancellation stays silent (the user asked for it);
// errors fade the shader out before alerting.
- (void)finishGenerationWithOverlay:(ApolloThemeGenerationOverlayView *)overlay
                              error:(NSError *)error
                         errorTitle:(NSString *)errorTitle
                       errorMessage:(NSString *)fallbackMessage
                          onSuccess:(void (^)(void))onSuccess {
    if (ApolloThemeAIErrorIsCancellation(error)) return; // overlay already dismissed itself
    if (error) {
        [overlay dismissAnimated];
        [self presentAlertWithTitle:errorTitle
                             message:error.localizedDescription ?: fallbackMessage];
        return;
    }
    UINotificationFeedbackGenerator *done = [[UINotificationFeedbackGenerator alloc] init];
    [done notificationOccurred:UINotificationFeedbackTypeSuccess]; // themes are ready
    onSuccess(); // sheet slides up behind the colour field…
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [overlay dismissAnimated]; // …and the field melts away to reveal it
    });
}

- (void)generateAIThemeFromPrompt:(NSString *)prompt {
    NSString *trimmed = [prompt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) {
        [self presentAlertWithTitle:@"Describe a Theme"
                             message:@"Describe the kind of theme you want first."];
        return;
    }
    ApolloThemeGenerationOverlayView *overlay =
        [self presentGenerationOverlayWithHeadline:@"Creating Themes"
                                       statusLines:@[@"Asking the on-device model…",
                                                     @"Finding the iconic colors…",
                                                     @"Reading the color wheel…",
                                                     @"Staging light & dark surfaces…",
                                                     @"Shaping subtle, balanced & bold…",
                                                     @"Checking contrast & readability…",
                                                     @"Polishing the details…"]
                                         orbColors:nil];
    ApolloThemeAIGenerateThemeSet(trimmed, ^(NSDictionary *themeSet, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *effective = (!error && !themeSet)
                ? [NSError errorWithDomain:@"ApolloThemeAI" code:5
                                  userInfo:@{NSLocalizedDescriptionKey: @"Try a different description, or start from scratch."}]
                : error;
            [self finishGenerationWithOverlay:overlay
                                        error:effective
                                   errorTitle:@"Couldn’t Generate Theme"
                                 errorMessage:@"Try a different description, or start from scratch."
                                    onSuccess:^{ [self presentThemeSet:themeSet selectedIntensity:nil]; }];
        });
    });
}

- (void)presentThemeSet:(NSDictionary *)themeSet selectedIntensity:(NSString *)selectedIntensity {
    ApolloThemeVariantSetSheetViewController *sheet = [[ApolloThemeVariantSetSheetViewController alloc] init];
    sheet.accentColor = [self themeAccentColor];
    sheet.themeSet = themeSet;
    sheet.mode = ApolloThemeModeKey(CurrentAppearanceMode(self.traitCollection));
    sheet.initialSelectedIntensity = selectedIntensity;
    __weak typeof(self) weakSelf = self;
    sheet.onUse = ^(NSString *intensity) { [weakSelf saveThemeSet:themeSet selectedIntensity:intensity apply:YES edit:NO]; };
    sheet.onEdit = ^(NSString *intensity) { [weakSelf saveThemeSet:themeSet selectedIntensity:intensity apply:NO edit:YES]; };
    sheet.onRegenerate = ^{ [weakSelf generateAIThemeFromPrompt:themeSet[@"originalPrompt"] ?: @""]; };
    sheet.onRefine = ^(NSString *intensity, NSString *instruction) { [weakSelf refineThemeSet:themeSet selectedIntensity:intensity instruction:instruction]; };
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)refineThemeSet:(NSDictionary *)themeSet selectedIntensity:(NSString *)intensity instruction:(NSString *)instruction {
    ApolloThemeGenerationOverlayView *overlay =
        [self presentGenerationOverlayWithHeadline:@"Updating Themes"
                                       statusLines:@[@"Rethinking the seed colors…",
                                                     @"Applying your tweak…",
                                                     @"Rebuilding all three variants…",
                                                     @"Checking contrast & readability…",
                                                     @"Almost there…"]
                                         orbColors:[self orbColorsFromThemeSet:themeSet]];
    ApolloThemeAIRefineThemeSet(themeSet, intensity, instruction, ^(NSDictionary *updated, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *effective = (!error && !updated)
                ? [NSError errorWithDomain:@"ApolloThemeAI" code:5
                                  userInfo:@{NSLocalizedDescriptionKey: @"Try a different tweak, or edit manually."}]
                : error;
            [self finishGenerationWithOverlay:overlay
                                        error:effective
                                   errorTitle:@"Couldn’t Update Theme"
                                 errorMessage:@"Try a different tweak, or edit manually."
                                    onSuccess:^{ [self presentThemeSet:updated selectedIntensity:intensity]; }];
        });
    });
}

- (void)saveThemeSet:(NSDictionary *)themeSet selectedIntensity:(NSString *)intensity apply:(BOOL)apply edit:(BOOL)edit {
    NSDictionary *variant = [self variantNamed:intensity inThemeSet:themeSet] ?: [themeSet[@"variants"] firstObject];
    if (!variant) return;
    NSString *name = [themeSet[@"name"] isKindOfClass:NSString.class] && [themeSet[@"name"] length] ? themeSet[@"name"] : @"Generated Theme";
    ApolloLog(@"ThemeUI: saving AI-generated theme '%@' apply=%d edit=%d", name, apply, edit);
    ApolloThemeStore *store = [self store];
    NSDictionary *input = [self v2InputFromAIColors:variant[@"colors"] ?: @{}];
    // The palette engine always derives text/mutedText (contrast-guaranteed,
    // tinted from the primary seed), so Advanced is on by default. It does
    // NOT produce a separator colour, so that key is absent from `input` and
    // the Compiler auto-derives it, same as a manually-created theme that
    // leaves it unset.
    // The store variant matches the chosen intensity so the Compiler's
    // derived tokens (separator strength, fills) follow the tier's
    // personality; the input colours themselves already bake the tier in.
    NSString *themeID = [store createThemeNamed:name
                                          input:input
                                        variant:ApolloThemeVariantFromKey(intensity)
                         advancedOptionsEnabled:YES
                                    generation:@{ @"source": @"ai",
                                                  @"prompt": themeSet[@"originalPrompt"] ?: @"",
                                                  @"seeds": [themeSet[@"seeds"] isKindOfClass:NSDictionary.class] ? themeSet[@"seeds"] : @{},
                                                  @"intensity": intensity ?: @"balanced",
                                                  @"themeJSON": themeSet[@"themeJSON"] ?: @"" }];
    if (apply) [self applyThemeID:themeID];
    [self.tableView reloadData];
    if (edit) [self openEditorForThemeID:themeID];
}

@end
