#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

// Post & Thread (Duo, flat, landscape, Split View on): what a post shows in
// the left column beside its comments. Media posts (images, galleries, videos,
// GIFs) play in Gallery View's own pager, embedded; link posts load their page
// in Safari's view controller, as Apollo's in-app browser does, or with Link
// Posts set to Tap to Load show their headline and preview on a card until
// tapped. Text posts show their title, text (pictures included) and poll, and
// crossposts their title and the card of the post they share, on a card, as
// the comments header draws them. Interactive posts show their live widget,
// or with Live Interactive Posts off a card offering the setting. A text post
// with no text or poll keeps the feed rail beside it.
@interface ApolloDuoPostContentViewController : UIViewController
/// Whether `link` (an RDKLink) has content for the left column. Cached per link.
+ (BOOL)hasContentForLink:(nullable id)link;
/// nil when the post has nothing to show beside its comments.
+ (nullable instancetype)contentForLink:(nullable id)link;
/// The RDKLink this column shows.
@property(nonatomic, weak, readonly, nullable) id link;
/// YES for media, NO for a web page.
@property(nonatomic, readonly) BOOL showsMedia;
/// YES when the post's title leads its card here (text posts, polls and
/// crossposts), so the comments header leaves it out too.
@property(nonatomic, readonly) BOOL showsTitle;
/// Set before the column appears, from the feed card the post opened from, so
/// the column picks up from it: the album page the card was on, the pictures
/// it shows (by item), and the video it was playing.
@property(nonatomic) NSInteger startIndex;
@property(nonatomic, copy, nullable) NSDictionary<NSNumber *, UIImage *> *feedImages;
- (void)continueFromPlayer:(nullable AVPlayer *)player;
/// Stops video and audio while the column is out of sight, and hands the
/// video's place back to the feed card's player.
- (void)pausePlayback;
/// Ends a Back swipe from the column's edge as cancelled; the host calls it
/// before taking the column off screen.
- (void)cancelEdgeBack;
/// Runs for every state of a rightward swipe on the column (from its leading
/// edge, the one it covers for the page beneath it, or anywhere on media that
/// doesn't take it): the host drives that page's Back with it, as the Duo's
/// own Back swipe does.
@property(nonatomic, copy, nullable) void (^edgeBack)(UIPanGestureRecognizer *pan);
/// Where the comments beside the column start (below the floating buttons),
/// in the column's coordinates: a long body starts level with them.
@property(nonatomic) CGFloat contentTop;
@end

/// The comments header `header` of `link` (an RDKLink) left `pieces` out of
/// its layout (its text and poll, its crosspost card, or its interactive
/// widget): the post's column, if one is up, shows them. Any thread.
FOUNDATION_EXTERN void ApolloDuoPostContentOfferBody(id _Nullable header, id _Nullable link, NSArray *_Nullable pieces);
/// Every column showing `link` lets go of its body, so the comments header
/// takes it back when it next lays out. Main thread.
FOUNDATION_EXTERN void ApolloDuoPostContentReleaseBody(id _Nullable link);

NS_ASSUME_NONNULL_END
