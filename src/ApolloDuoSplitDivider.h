#import <UIKit/UIKit.h>

// An owned grip, independent of UIKit's private separator recognizers.
@interface ApolloDuoSplitDivider : UIView
@property(nonatomic, readonly) BOOL dragging;
@property(nonatomic, copy) BOOL (^canBegin)(void);
@property(nonatomic, copy) void (^changeWidth)(CGFloat width, BOOL commit);
// The leading (feed) and trailing (thread) columns' views. While dragging, the
// one growing past its starting width is blurred, as iOS does with a window
// that grows.
@property(nonatomic, copy) NSArray<UIView *> *(^columnViews)(void);
- (void)updateWithDivider:(CGFloat)x trailingInset:(CGFloat)inset enabled:(BOOL)enabled;
- (void)cancel;
@end
