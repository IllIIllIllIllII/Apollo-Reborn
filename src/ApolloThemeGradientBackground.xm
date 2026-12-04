#import "ApolloThemeGradientBackground.h"
#import "ApolloThemeRuntime.h"
#import "ApolloCommon.h"
#import "ApolloClasses.h"
#import "ApolloImmersiveHeaderBackground.h"
#import "ApolloSwiftRuntime.h"

@interface ASTableView : UITableView
@end

@interface ASCollectionView : UICollectionView
@end

@interface UITableViewCellContentView : UIView
@end

@interface ASCellNode : NSObject
@end

// The ASDisplayNode members used on a row's node.
@protocol ApolloThemeGradientRowNode <NSObject>
@property (nonatomic, copy) UIColor *backgroundColor;
@property (nonatomic, getter=isOpaque) BOOL opaque;
@end

// Installed as the list's backgroundView, which sits behind every row and
// stays put while the rows scroll. The list keeps its own page-colored
// background underneath, so a clear row looks the same whenever the view is
// hidden (an appearance without the gradient) or removed.
@implementation ApolloThemeGradientView

+ (Class)layerClass {
    return [CAGradientLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        CAGradientLayer *layer = (CAGradientLayer *)self.layer;
        layer.startPoint = CGPointMake(0.5, 0.0);
        layer.endPoint = CGPointMake(0.5, 1.0);
    }
    return self;
}

- (void)refreshColors {
    UIColor *top = nil, *bottom = nil;
    BOOL on = ApolloThemeRuntimeGradientColors(self.traitCollection, &top, &bottom);
    self.hidden = !on;
    if (on) ((CAGradientLayer *)self.layer).colors = @[(id)top.CGColor, (id)bottom.CGColor];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self refreshColors];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self refreshColors];
}

@end

// A gradient another backdrop draws under its own content.
static ApolloThemeGradientView *HostedGradientView(UIView *background) {
    for (UIView *subview in background.subviews) {
        if ([subview isKindOfClass:[ApolloThemeGradientView class]]) return (ApolloThemeGradientView *)subview;
    }
    return nil;
}

// UITableView and UICollectionView both have backgroundView.
static ApolloThemeGradientView *GradientViewOfList(UIScrollView *list) {
    UIView *background = [(UITableView *)list backgroundView];
    if ([background isKindOfClass:[ApolloThemeGradientView class]]) return (ApolloThemeGradientView *)background;
    return HostedGradientView(background);
}

// Rows in the page or card color turn clear, so the gradient shows behind
// every row rather than only between them.
static BOOL ClearsOverGradient(UIColor *color, UITraitCollection *traits) {
    return ApolloThemeRuntimeIsPageColor(color, traits) || ApolloThemeRuntimeIsCardColor(color, traits);
}

// The list a cell sits in, when that list shows the gradient.
// A table row sits in a UITableViewWrapperView, so look a few levels up.
static UIScrollView *GradientListOfCell(UIView *cell) {
    UIView *list = cell.superview;
    for (int i = 0; list && i < 3; i++, list = list.superview) {
        if ([list isKindOfClass:[UITableView class]] || [list isKindOfClass:[UICollectionView class]]) {
            return GradientViewOfList((UIScrollView *)list) ? (UIScrollView *)list : nil;
        }
    }
    return nil;
}

BOOL ApolloThemeGradientShowsThroughCell(UIView *cell) {
    return cell && ApolloThemeRuntimeGradientEnabled() && GradientListOfCell(cell) != nil;
}

// Set on a row node once it has shown over the gradient, so the node's own
// background setter keeps it clear (see the ASCellNode hook).
static const void *kOverGradientKey = &kOverGradientKey;

// Only comments flatten a new-reply tint. Other rows use similar colors
// for selection and unread indicators.
static UIColor *GradientRowColor(id node, UIColor *color, UITraitCollection *traits) {
    if (ClearsOverGradient(color, traits)) return UIColor.clearColor;
    if (ApolloClassCommentCellNode && [node isKindOfClass:ApolloClassCommentCellNode]) {
        return ApolloThemeRuntimeTranslucentAccentMix(color, traits);
    }
    return nil;
}

// A row node, and the row nodes it nests (a tweak's row can pair two of
// Apollo's), with the full-width fill some rows draw behind an inset card.
static void PrepareRowNode(id<ApolloThemeGradientRowNode> node, UITraitCollection *traits, BOOL nested) {
    if (![node respondsToSelector:@selector(setOpaque:)]) return;
    if (!objc_getAssociatedObject(node, kOverGradientKey)) {
        objc_setAssociatedObject(node, kOverGradientKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Profile menu rows fill their width with a page-colored node behind
    // the inset card.
    id<ApolloThemeGradientRowNode> fill = ApolloObjectIvar(node, "backgroundNode");
    if ([fill respondsToSelector:@selector(setOpaque:)] && ClearsOverGradient(fill.backgroundColor, traits)) {
        fill.backgroundColor = UIColor.clearColor;
        fill.opaque = NO;
    }
    if (nested && ApolloClassASCellNode) {
        for (id<ApolloThemeGradientRowNode> subnode in (NSArray *)ApolloSendObject(node, @selector(subnodes))) {
            if ([subnode isKindOfClass:ApolloClassASCellNode]) PrepareRowNode(subnode, traits, NO);
        }
    }
    UIColor *background = node.backgroundColor;
    UIColor *replacement = GradientRowColor(node, background, traits);
    if (replacement) node.backgroundColor = replacement;
    // A clear but opaque node draws black.
    if (node.opaque && (replacement || (background && CGColorGetAlpha([background resolvedColorWithTraitCollection:traits].CGColor) < 0.01))) {
        node.opaque = NO;
    }
}

static BOOL IsPostNode(id node) {
    return (ApolloClassLargePostCellNode && [node isKindOfClass:ApolloClassLargePostCellNode]) ||
           (ApolloClassCompactPostCellNode && [node isKindOfClass:ApolloClassCompactPostCellNode]);
}

// Texture copies the node's fill once. That copy can outlive the theme,
// so let the post or comment node alone draw its background and tint.
static void ClearRowBacking(UIView *view, BOOL nodeDrawsFill, UITraitCollection *traits) {
    UIColor *color = view.backgroundColor;
    if (!color || [color isEqual:UIColor.clearColor]) return;
    if (nodeDrawsFill || ClearsOverGradient(color, traits)) view.backgroundColor = UIColor.clearColor;
}

static void PrepareCell(UIScrollView *list, UIView *cell) {
    if (!GradientViewOfList(list)) return;
    UITraitCollection *traits = list.traitCollection;
    id<ApolloThemeGradientRowNode> node = ApolloSendObject(cell, @selector(node));
    BOOL post = IsPostNode(node);
    BOOL nodeDrawsFill = post || (ApolloClassCommentCellNode && [node isKindOfClass:ApolloClassCommentCellNode]);
    ClearRowBacking(cell, nodeDrawsFill, traits);
    if ([cell isKindOfClass:[UITableViewCell class]]) {
        UITableViewCell *row = (UITableViewCell *)cell;
        ClearRowBacking(row.contentView, nodeDrawsFill, traits);
        if (post) ClearRowBacking(row.selectedBackgroundView, YES, traits);
    }
    PrepareRowNode(node, traits, YES);
}

static UIColor *ReplacementRowColor(id node, UIColor *color) {
    if (!ApolloThemeRuntimeGradientEnabled() || !objc_getAssociatedObject(node, kOverGradientKey)) return nil;
    return GradientRowColor(node, color, nil);
}

static void MakeRowTransparent(id row) {
    id<ApolloThemeGradientRowNode> node = (id<ApolloThemeGradientRowNode>)row;
    if (node.opaque) node.opaque = NO;
}

// Cells are direct subviews of the list. Reading them this way, rather than
// through visibleCells, never makes the list lay out.
static void PrepareVisibleCells(UIScrollView *list) {
    for (UIView *subview in list.subviews) {
        if ([subview isKindOfClass:[UITableViewCell class]] || [subview isKindOfClass:[UICollectionViewCell class]]) {
            PrepareCell(list, subview);
        }
    }
}

static void SyncList(UIScrollView *list) {
    UIView *background = [(UITableView *)list backgroundView];
    if ([background isKindOfClass:[ApolloImmersiveHeaderBackgroundView class]]) {
        // Subreddit and profile banners draw the gradient under their artwork.
        [(ApolloImmersiveHeaderBackgroundView *)background syncThemeGradient];
        if (HostedGradientView(background)) PrepareVisibleCells(list);
        return;
    }
    ApolloThemeGradientView *gradient = GradientViewOfList(list);
    BOOL wants = ApolloThemeRuntimeGradientEnabled() &&
                 ApolloThemeRuntimeIsPageColor(list.backgroundColor, list.traitCollection);
    if (!wants) {
        if (gradient) [(UITableView *)list setBackgroundView:nil];
        return;
    }
    if (!gradient) {
        // A list showing its own background view (an empty state) keeps it.
        if ([(UITableView *)list backgroundView]) return;
        // A gradient the list no longer owns would sit over its rows.
        NSUInteger strays = 0;
        for (UIView *subview in list.subviews) {
            if (![subview isKindOfClass:[ApolloThemeGradientView class]]) continue;
            [subview removeFromSuperview];
            strays++;
        }
        if (strays) ApolloLog(@"ThemeGradient: removed %lu stray gradient view(s) from %@", (unsigned long)strays, NSStringFromClass([list class]));
        gradient = [[ApolloThemeGradientView alloc] initWithFrame:list.bounds];
        [(UITableView *)list setBackgroundView:gradient];
    }
    [gradient refreshColors];
    PrepareVisibleCells(list);
}

// Hot path for every list: nothing to do unless a theme has the gradient on
// or this list still carries one.
void ApolloThemeGradientBackgroundSyncList(UIScrollView *list) {
    SyncList(list);
}

static void SyncListIfNeeded(UIScrollView *list) {
    if (!ApolloThemeRuntimeGradientEnabled() && !GradientViewOfList(list)) return;
    SyncList(list);
}

static void RefreshListsInView(UIView *view, NSUInteger *outCount) {
    if ([view isKindOfClass:[UITableView class]] || [view isKindOfClass:[UICollectionView class]]) {
        UIScrollView *list = (UIScrollView *)view;
        SyncList(list);
        if (GradientViewOfList(list)) (*outCount)++;
    }
    for (UIView *subview in view.subviews) RefreshListsInView(subview, outCount);
}

void ApolloThemeGradientBackgroundRefresh(void) {
    NSUInteger count = 0;
    for (UIWindow *window in ApolloAllWindows()) RefreshListsInView(window, &count);
    ApolloLog(@"ThemeGradient: refresh (enabled=%d, %lu list(s) with a gradient)",
              ApolloThemeRuntimeGradientEnabled(), (unsigned long)count);
}

%group ApolloThemeGradientLists

// Only lists in a window: a table sets its appearance color during its own
// setup, which loses a background view set then but leaves it on screen.
// Lists off screen catch up in didMoveToWindow.
%hook UITableView
- (void)setBackgroundColor:(UIColor *)color {
    %orig;
    if (self.window) SyncListIfNeeded(self);
}

// A list off screen during a theme change (another tab) misses the refresh
// walk, so it catches up here.
- (void)didMoveToWindow {
    %orig;
    if (self.window) SyncListIfNeeded(self);
}
%end

%hook UICollectionView
- (void)setBackgroundColor:(UIColor *)color {
    %orig;
    if (self.window) SyncListIfNeeded(self);
}

// A list off screen during a theme change (another tab) misses the refresh
// walk, so it catches up here.
- (void)didMoveToWindow {
    %orig;
    if (self.window) SyncListIfNeeded(self);
}
%end

// UIKit rows (Settings and other plain lists) are painted from their own
// setup and on every highlight change, after the list's last refresh, so the
// setters clear them as they're painted. A tapped row's highlight color is
// neither page nor card, so it still shows.
%hook UITableViewCell
- (void)setBackgroundColor:(UIColor *)color {
    %orig;
    if (!ApolloThemeRuntimeGradientEnabled()) return;
    UIScrollView *list = GradientListOfCell(self);
    if (list && ClearsOverGradient(self.backgroundColor, list.traitCollection)) %orig(UIColor.clearColor);
}

- (void)setSelectedBackgroundView:(UIView *)view {
    %orig;
    if (!view || !ApolloThemeRuntimeGradientEnabled()) return;
    UIScrollView *list = GradientListOfCell(self);
    // Posts can stay selected after the thread closes. The node handles presses.
    if (list && IsPostNode(ApolloSendObject(self, @selector(node)))) ClearRowBacking(view, YES, list.traitCollection);
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window || !ApolloThemeRuntimeGradientEnabled()) return;
    UIScrollView *list = GradientListOfCell(self);
    if (list) PrepareCell(list, self);
}
%end

// Rows paint their content view too.
%hook UITableViewCellContentView
- (void)setBackgroundColor:(UIColor *)color {
    %orig;
    if (!ApolloThemeRuntimeGradientEnabled()) return;
    UIView *cell = [(UIView *)self superview];
    UIScrollView *list = [cell isKindOfClass:[UITableViewCell class]] ? GradientListOfCell(cell) : nil;
    if (list && ClearsOverGradient([(UIView *)self backgroundColor], list.traitCollection)) %orig(UIColor.clearColor);
}
%end

%hook UICollectionViewCell
- (void)setBackgroundColor:(UIColor *)color {
    %orig;
    if (!ApolloThemeRuntimeGradientEnabled()) return;
    UIScrollView *list = GradientListOfCell(self);
    if (list && ClearsOverGradient(self.backgroundColor, list.traitCollection)) %orig(UIColor.clearColor);
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window || !ApolloThemeRuntimeGradientEnabled()) return;
    UIScrollView *list = GradientListOfCell(self);
    if (list) PrepareCell(list, self);
}
%end

%end

%group ApolloThemeGradientTextureRows

// Comment rows have their own setter (ApolloSwipeUpComments.xm hooks it), and
// in sim builds that copy is taken before the ASCellNode hook below exists, so
// these rows need theirs.
%hook _TtC6Apollo15CommentCellNode
- (void)setBackgroundColor:(UIColor *)color {
    UIColor *replacement = ReplacementRowColor(self, color);
    %orig(replacement ?: color);
    if (replacement) MakeRowTransparent(self);
}
%end

%hook _TtC6Apollo20MoreCommentsCellNode
- (void)setBackgroundColor:(UIColor *)color {
    UIColor *replacement = ReplacementRowColor(self, color);
    %orig(replacement ?: color);
    if (replacement) MakeRowTransparent(self);
}
%end

%hook _TtC6Apollo26ViewParentCommentsCellNode
- (void)setBackgroundColor:(UIColor *)color {
    UIColor *replacement = ReplacementRowColor(self, color);
    %orig(replacement ?: color);
    if (replacement) MakeRowTransparent(self);
}
%end

%hook _TtC6Apollo18NoCommentsCellNode
- (void)setBackgroundColor:(UIColor *)color {
    UIColor *replacement = ReplacementRowColor(self, color);
    %orig(replacement ?: color);
    if (replacement) MakeRowTransparent(self);
}
%end

// Texture's lists replace didMoveToWindow without calling UIKit's, so the
// UITableView and UICollectionView hooks above never see them arrive.
%hook ASTableView
- (void)didMoveToWindow {
    %orig;
    if ([(UIView *)self window]) SyncListIfNeeded((UIScrollView *)self);
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (ApolloThemeRuntimeGradientEnabled()) PrepareCell((UIScrollView *)self, cell);
}
%end

// Apollo paints a row node again long after it scrolled in: the card color
// back after a tap's highlight, and the whole list on the appearance flips iOS
// makes for its snapshots when the app goes to the background. Those rows
// stayed solid over the gradient. A highlight's own color still shows. This
// can run off the main thread, so it reads only the node.
%hook ASCellNode
- (void)setBackgroundColor:(UIColor *)color {
    UIColor *replacement = ReplacementRowColor(self, color);
    %orig(replacement ?: color);
    if (replacement) MakeRowTransparent(self);
}
%end

%hook ASCollectionView
- (void)didMoveToWindow {
    %orig;
    if ([(UIView *)self window]) SyncListIfNeeded((UIScrollView *)self);
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (ApolloThemeRuntimeGradientEnabled()) PrepareCell((UIScrollView *)self, cell);
}
%end

%end

%ctor {
    %init(ApolloThemeGradientLists, UITableViewCellContentView = objc_getClass("UITableViewCellContentView"));
    BOOL textureRows = ApolloClassASTableView && ApolloClassASCollectionView && ApolloClassASCellNode;
    if (textureRows) {
        %init(ApolloThemeGradientTextureRows, ASTableView = ApolloClassASTableView,
              ASCollectionView = ApolloClassASCollectionView, ASCellNode = ApolloClassASCellNode);
    }
    ApolloLog(@"ThemeGradient: hooks installed (texture rows=%d)", textureRows);
}
