#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// A profile section shown full screen on the open Duo keeps one way back to
// the rest of the profile: a small glass tab on the leading edge with the
// profile's avatar. Tapping it, or dragging it inward, turns it into a glass
// sidebar over the page with the profile's identity and its sections. The
// split (ApolloDuoSplitView.xm) owns what the rows do; this owns the views,
// the morph between tab and panel, and their gestures.
@interface ApolloDuoAccountSidebar : NSObject
- (instancetype)initWithContainer:(UIView *)container NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, weak, readonly, nullable) UIView *container;
// Rows, grouped (ApolloDuoAccountPanelGroups).
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *groups;
// Apollo's own icons, for a section with no symbol of its own.
@property(nonatomic, copy, nullable) NSDictionary<NSString *, UIImage *> *nativeImages;
// The section showing: tinted, with a checkmark.
@property(nonatomic, copy, nullable) NSString *currentTitle;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, strong, nullable) UIImage *avatar;
// A row was chosen; nil is View Profile. The panel is already closing.
@property(nonatomic, copy, nullable) void (^didSelect)(NSString *_Nullable title);
// Before the panel opens, to bring its rows and identity up to date.
@property(nonatomic, copy, nullable) void (^willOpen)(void);
@property(nonatomic, readonly) BOOL tabShown;
// Any of the panel on screen, settled or moving.
@property(nonatomic, readonly) BOOL panelVisible;
// What a section's page keeps clear on its leading side for the tab.
@property(nonatomic, readonly) CGFloat reserve;
- (void)setTabShown:(BOOL)shown animated:(BOOL)animated;
- (void)openAnimated:(BOOL)animated;
- (void)closeAnimated:(BOOL)animated;
// Follows the container's size, safe area, direction and text size.
- (void)layout;
- (void)bringToFront;
- (void)reloadRows;
- (void)remove;
@end

NS_ASSUME_NONNULL_END
