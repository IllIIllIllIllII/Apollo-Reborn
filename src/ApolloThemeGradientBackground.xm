#import "ApolloThemeGradientBackground.h"
#import "ApolloThemeRuntime.h"
#import "ApolloCommon.h"
#import "ApolloClasses.h"

@interface ASTableView : UITableView
@end

@interface ASCollectionView : UICollectionView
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
@interface ApolloThemeGradientView : UIView
- (void)refreshColors;
@end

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

// UITableView and UICollectionView both have backgroundView.
static ApolloThemeGradientView *GradientViewOfList(UIScrollView *list) {
    UIView *background = [(UITableView *)list backgroundView];
    return [background isKindOfClass:[ApolloThemeGradientView class]] ? (ApolloThemeGradientView *)background : nil;
}

// Texture copies a row node's background to its cell, so a page-colored row
// is opaque over the gradient. Clear both. Not opaque either: a node that
// draws its own contents would otherwise fill the clear areas with black.
static void PrepareCell(UIScrollView *list, UIView *cell) {
    if (!GradientViewOfList(list)) return;
    UITraitCollection *traits = list.traitCollection;
    if (ApolloThemeRuntimeIsPageColor(cell.backgroundColor, traits)) cell.backgroundColor = UIColor.clearColor;
    id<ApolloThemeGradientRowNode> node = [cell respondsToSelector:@selector(node)] ? ApolloSendObject(cell, @selector(node)) : nil;
    if (![node respondsToSelector:@selector(setOpaque:)]) return;
    if (!ApolloThemeRuntimeIsPageColor(node.backgroundColor, traits)) return;
    node.backgroundColor = UIColor.clearColor;
    node.opaque = NO;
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

%end

%group ApolloThemeGradientTextureRows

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
    %init(ApolloThemeGradientLists);
    if (ApolloClassASTableView && ApolloClassASCollectionView) {
        %init(ApolloThemeGradientTextureRows, ASTableView = ApolloClassASTableView,
              ASCollectionView = ApolloClassASCollectionView);
    }
    ApolloLog(@"ThemeGradient: hooks installed (texture rows=%d)",
              ApolloClassASTableView != Nil && ApolloClassASCollectionView != Nil);
}
