#import "ApolloDuoPostContent.h"
#import "ApolloFeedMediaMenu.h"
#import "ApolloFrameRate.h"
#import "ApolloGalleryFeed.h"
#import "ApolloGalleryImageLoader.h"
#import "ApolloGalleryImageViewer.h"
#import "ApolloGallerySource.h"
#import "ApolloState.h"
#import "ApolloThemeRuntime.h"
#import "UserDefaultConstants.h"
#import "ApolloCommon.h"
#import "ApolloClasses.h"
#import <SafariServices/SafariServices.h>
#import <objc/message.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, ApolloDuoPostContentKind) {
    ApolloDuoPostContentKindNone = 0,
    ApolloDuoPostContentKindMedia,
    ApolloDuoPostContentKindWeb,
    ApolloDuoPostContentKindText,
};

// On an RDKLink: its ApolloDuoPostContentKind, worked out once.
static char kApolloDuoPostContentKindKey;

static id ApolloDuoPostObject(id link, SEL selector) {
    return [link respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(link, selector) : nil;
}

// RDKLink's isSelfPost; its selfPost property reads NO on text posts.
static BOOL ApolloDuoPostIsSelf(id link) {
    SEL selector = [link respondsToSelector:@selector(isSelfPost)] ? @selector(isSelfPost) : @selector(selfPost);
    return [link respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(link, selector);
}

// A page for the column: an http(s) address off Reddit's own hosts. Reddit's
// posts, galleries and media open in Apollo, never in a browser.
static NSURL *ApolloDuoPostWebURL(id link) {
    if (!link || ApolloDuoPostIsSelf(link)) return nil;
    NSURL *url = ApolloDuoPostObject(link, @selector(URL));
    if (![url isKindOfClass:NSURL.class]) return nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
    NSString *host = url.host.lowercaseString;
    if (!host.length || [host isEqualToString:@"reddit.com"] || [host hasSuffix:@".reddit.com"]
        || [host isEqualToString:@"redd.it"] || [host hasSuffix:@".redd.it"]) return nil;
    return url;
}

// The post's media as Gallery View items, from the JSON Apollo parsed it from:
// one item for an image, video or GIF, one per picture for a gallery. A text
// post's pictures stay in its text.
static ApolloGalleryFeed *ApolloDuoPostMediaFeed(id link) {
    NSDictionary *post = link ? ApolloGallerySourcePostForLink(link) : nil;
    if (!post) return nil;
    NSString *subreddit = ApolloDuoPostObject(link, @selector(subreddit));
    ApolloGalleryFeed *feed = [[ApolloGalleryFeed alloc]
        initWithSubreddit:[subreddit isKindOfClass:NSString.class] ? subreddit : @""];
    // No cursor: the feed is complete as seeded and never loads a page.
    BOOL seeded = [feed seedFromListing:@{@"children": @[@{@"kind": @"t3", @"data": post}], @"after": NSNull.null}];
    return seeded && feed.items.count ? feed : nil;
}

// A post with words to read under it (a poll with no text has none).
static BOOL ApolloDuoPostHasBodyText(id link) {
    NSString *text = ApolloDuoPostObject(link, @selector(selfText));
    return [text isKindOfClass:NSString.class]
        && [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}

static BOOL ApolloDuoPostHasText(id link) {
    return ApolloDuoPostIsSelf(link) && ApolloDuoPostHasBodyText(link);
}

static ApolloDuoPostContentKind ApolloDuoPostContentKindForLink(id link, ApolloGalleryFeed **feedOut) {
    if (!link) return ApolloDuoPostContentKindNone;
    NSNumber *cached = objc_getAssociatedObject(link, &kApolloDuoPostContentKindKey);
    if (cached && !feedOut) return (ApolloDuoPostContentKind)cached.integerValue;
    ApolloGalleryFeed *feed = ApolloDuoPostMediaFeed(link);
    ApolloDuoPostContentKind kind = feed ? ApolloDuoPostContentKindMedia
        : ApolloDuoPostWebURL(link) ? ApolloDuoPostContentKindWeb
        : ApolloDuoPostHasText(link) ? ApolloDuoPostContentKindText : ApolloDuoPostContentKindNone;
    // A post opened from a link has its JSON only once its comments load, so
    // nothing to show isn't final until then.
    if (!cached) ApolloLog(@"[DuoPostContent] post kind %ld (self %d, text %d)", (long)kind,
                           ApolloDuoPostIsSelf(link), ApolloDuoPostHasText(link));
    if (kind != ApolloDuoPostContentKindNone || ApolloGallerySourcePostForLink(link))
        objc_setAssociatedObject(link, &kApolloDuoPostContentKindKey, @(kind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (feedOut) *feedOut = feed;
    return kind;
}

// The column's media as the feed menu's items, or nil when one of them has no
// file to save yet (a hosted video still to resolve).
static NSArray<ApolloSaveAllMediaItem *> *ApolloDuoPostSaveItems(NSArray<ApolloGalleryItem *> *items) {
    NSMutableArray<ApolloSaveAllMediaItem *> *saves = [NSMutableArray arrayWithCapacity:items.count];
    for (ApolloGalleryItem *item in items) {
        BOOL video = item.kind == ApolloGalleryMediaKindVideo;
        NSURL *url = video ? (item.videoDownloadURL ?: item.videoURL) : item.imageURL;
        if (!url || (video && item.needsHostedVideoResolution)) return nil;
        // An animation served only as MP4 saves as a video.
        if (!video && [url.pathExtension.lowercaseString isEqualToString:@"mp4"]) video = YES;
        [saves addObject:[[ApolloSaveAllMediaItem alloc] initWithURL:url isVideo:video]];
    }
    return saves.count ? saves : nil;
}

// The column's videos follow Settings > Media > Unmute Videos in Comments:
// Always plays them with sound, Remember keeps the last choice made in a
// column, and Default starts them muted.
static NSString *const kApolloDuoPostContentMutedKey = @"ApolloDuoPostContentVideosMuted";

static BOOL ApolloDuoPostContentStartsMuted(void) {
    if (sUnmuteCommentsVideos == 2) return NO;
    if (sUnmuteCommentsVideos != 1) return YES;
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:kApolloDuoPostContentMutedKey];
    return stored ? [stored boolValue] : YES;
}

@interface ApolloDuoPostContentViewController () <SFSafariViewControllerDelegate, UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIPanGestureRecognizer *edgePan;
@property(nonatomic, weak, readwrite) id link;
@property(nonatomic, readwrite) BOOL showsMedia;
@property(nonatomic, strong) ApolloGalleryFeed *feed;
@property(nonatomic, strong) ApolloGalleryImageViewer *viewer;
@property(nonatomic, strong) UIView *cover;
@property(nonatomic, strong) ApolloGalleryImageRequest *coverRequest;
@property(nonatomic, strong) NSURL *pageURL;
@property(nonatomic, strong) SFSafariViewController *safari;
// A text or interactive post's body, or the text under a media post's
// pictures, borrowed from the comments header.
@property(nonatomic, readwrite) BOOL showsBody;
@property(nonatomic, strong) id bodyScrollNode;
// Where the pager or its cover goes: the column itself, or above the text,
// with its height as a share of the column's width.
@property(nonatomic, strong) UIView *mediaHost;
@property(nonatomic) CGFloat mediaRatio;
// Tap to Load: the post's headline and preview until a tap loads the page.
@property(nonatomic, strong) UIView *linkPreview;
@property(nonatomic, strong) ApolloGalleryImageRequest *linkPreviewRequest;
@property(nonatomic, strong) UIView *edge;
// The feed's hold menu while it is up (ApolloFeedMediaMenu).
@property(nonatomic, strong) id menuSession;
// The feed card's video: its player and item (to hand the place back only to
// the same clip) and where it was when the post opened.
@property(nonatomic, weak) AVPlayer *feedPlayer;
@property(nonatomic, weak) AVPlayerItem *feedPlayerItem;
@property(nonatomic) CMTime feedPlaybackTime;
- (void)adoptBody:(id)body;
- (void)layoutMediaHost;
- (void)releaseBody;
@end

@implementation ApolloDuoPostContentViewController

- (BOOL)takesHeaderContent {
    return !self.showsMedia || self.showsBody;
}

+ (BOOL)hasContentForLink:(id)link {
    return ApolloDuoPostContentKindForLink(link, NULL) != ApolloDuoPostContentKindNone;
}

+ (instancetype)contentForLink:(id)link {
    ApolloGalleryFeed *feed = nil;
    ApolloDuoPostContentKind kind = ApolloDuoPostContentKindForLink(link, &feed);
    if (kind == ApolloDuoPostContentKindNone) return nil;
    if (kind == ApolloDuoPostContentKindMedia && !feed) feed = ApolloDuoPostMediaFeed(link);
    ApolloDuoPostContentViewController *content = [[self alloc] initWithNibName:nil bundle:nil];
    content.link = link;
    content.feed = kind == ApolloDuoPostContentKindMedia ? feed : nil;
    content.showsMedia = content.feed != nil;
    content.pageURL = content.feed ? nil : ApolloDuoPostWebURL(link);
    content.showsBody = content.feed ? ApolloDuoPostHasBodyText(link)
        : !content.pageURL && kind == ApolloDuoPostContentKindText;
    if (!content.feed && !content.pageURL && !content.showsBody) return nil;
    return content;
}

- (void)dealloc {
    [_coverRequest cancel];
    [_linkPreviewRequest cancel];
    [self releaseBody];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.clipsToBounds = YES;
    if (self.showsMedia) {
        // With text under it, the media sits at the top of the text's scroll.
        if (self.showsBody) {
            self.view.backgroundColor = ApolloThemePageBackgroundColor() ?: UIColor.systemBackgroundColor;
            [self installBody];
        } else {
            self.view.backgroundColor = UIColor.blackColor;
        }
        if (!self.mediaHost) self.mediaHost = self.view;
        ApolloGalleryItem *first = self.feed.items.firstObject;
        // Apollo blurs NSFW (per the account and Tag Filters) and spoiler media
        // until it is tapped; the column does the same before playing anything.
        if (first.shouldBlurThumbnail) [self installCover:first];
        else [self embedViewer];
    } else if (self.showsBody) {
        self.view.backgroundColor = ApolloThemePageBackgroundColor() ?: UIColor.systemBackgroundColor;
        [self installBody];
    } else {
        self.view.backgroundColor = ApolloThemePageBackgroundColor() ?: UIColor.systemBackgroundColor;
        if (sDuoPostLinksLoadAutomatically) [self installSafari];
        else [self installLinkPreview];
    }
    // Back from the leading edge, as on the page this column covers. The
    // pager's and the page's own drags wait for it to fail there.
    self.edgePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgePanned:)];
    self.edgePan.maximumNumberOfTouches = 1;
    self.edgePan.delegate = self;
    [self.view addGestureRecognizer:self.edgePan];
    self.edge = [UIView new];
    self.edge.userInteractionEnabled = NO;
    self.edge.backgroundColor = ApolloThemeSeparatorColor() ?: UIColor.separatorColor;
    [self.view addSubview:self.edge];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat hairline = 1 / (self.view.window.screen.scale ?: UIScreen.mainScreen.scale);
    self.edge.frame = CGRectMake(CGRectGetMaxX(bounds) - hairline, 0, hairline, bounds.size.height);
    [self layoutMediaHost];
    [self.view bringSubviewToFront:self.edge];
}

#pragma mark Media

- (void)embedViewer {
    if (self.viewer || !self.feed) return;
    ApolloGalleryImageViewer *viewer = [[ApolloGalleryImageViewer alloc] initWithFeed:self.feed
                                                                      initialIndex:self.startIndex];
    viewer.embedded = YES;
    // What the feed card already shows: its pictures until the full-size ones
    // land, and its video from where it was.
    [self.feedImages enumerateKeysAndObjectsUsingBlock:^(NSNumber *index, UIImage *image, __unused BOOL *stop) {
        [viewer setPlaceholderImage:image forItemAtIndex:index.integerValue];
    }];
    AVPlayer *feedPlayer = self.feedPlayer;
    if (feedPlayer && feedPlayer.currentItem == self.feedPlayerItem) {
        viewer.initialPlaybackTime = CMTIME_IS_VALID(feedPlayer.currentTime) ? feedPlayer.currentTime : self.feedPlaybackTime;
    } else if (CMTIME_IS_VALID(self.feedPlaybackTime)) {
        viewer.initialPlaybackTime = self.feedPlaybackTime;
    }
    viewer.embeddedVideosMuted = @(ApolloDuoPostContentStartsMuted());
    viewer.embeddedMuteChanged = ^(BOOL muted) {
        if (sUnmuteCommentsVideos == 1) [NSUserDefaults.standardUserDefaults setBool:muted forKey:kApolloDuoPostContentMutedKey];
    };
    // Holding the media opens the feed's menu for it.
    __weak ApolloDuoPostContentViewController *weakSelf = self;
    viewer.embeddedMenu = ^UIMenu *(NSInteger index, UIView *sourceView) {
        ApolloDuoPostContentViewController *content = weakSelf;
        NSArray<ApolloSaveAllMediaItem *> *items = ApolloDuoPostSaveItems(content.feed.items);
        if (!content || index < 0 || (!content.link && !items)) return nil;
        ApolloFeedMediaMenuSessionDidEnd(content.menuSession);
        content.menuSession = ApolloFeedMediaMenuSession(content.link, (NSUInteger)index, content.feed.items.count > 1,
                                                         content, sourceView, items);
        return ApolloFeedMediaMenuForSession(content.menuSession);
    };
    viewer.embeddedMenuDidEnd = ^{
        ApolloDuoPostContentViewController *content = weakSelf;
        id session = content.menuSession;
        content.menuSession = nil;
        ApolloFeedMediaMenuSessionDidEnd(session);
    };
    [self addChildViewController:viewer];
    UIView *mediaHost = self.mediaHost ?: self.view;
    viewer.view.frame = mediaHost.bounds;
    viewer.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [mediaHost insertSubview:viewer.view atIndex:0];
    [viewer didMoveToParentViewController:self];
    self.viewer = viewer;
    ApolloLog(@"[DuoPostContent] showing %lu media item(s)", (unsigned long)self.feed.items.count);
}

- (void)installCover:(ApolloGalleryItem *)item {
    UIView *mediaHost = self.mediaHost ?: self.view;
    UIView *cover = [[UIView alloc] initWithFrame:mediaHost.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.backgroundColor = UIColor.blackColor;
    UIImageView *thumbnail = [[UIImageView alloc] initWithFrame:cover.bounds];
    thumbnail.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    thumbnail.contentMode = UIViewContentModeScaleAspectFill;
    thumbnail.clipsToBounds = YES;
    [cover addSubview:thumbnail];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterialDark]];
    blur.frame = cover.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [cover addSubview:blur];
    UILabel *title = [UILabel new];
    title.text = item.isSpoiler ? @"Spoiler" : @"NSFW";
    title.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    UILabel *detail = [UILabel new];
    detail.text = @"Tap to Show";
    detail.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    for (UILabel *label in @[title, detail]) {
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
    }
    detail.textColor = [UIColor colorWithWhite:1 alpha:0.7];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, detail]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 4;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cover addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
    ]];
    cover.isAccessibilityElement = YES;
    cover.accessibilityLabel = [NSString stringWithFormat:@"%@, hidden", title.text];
    cover.accessibilityTraits = UIAccessibilityTraitButton;
    cover.accessibilityHint = @"Shows the media";
    [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(reveal)]];
    [mediaHost addSubview:cover];
    self.cover = cover;
    if (item.thumbnailURL) {
        self.coverRequest = [ApolloGalleryImageLoader.sharedLoader loadThumbnailAtURL:item.thumbnailURL completion:^(UIImage *image) {
            thumbnail.image = image;
        }];
    }
}

- (void)reveal {
    UIView *cover = self.cover;
    self.cover = nil;
    [self embedViewer];
    [cover.superview bringSubviewToFront:cover];
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2 animations:^{
        cover.alpha = 0;
    } completion:^(__unused BOOL finished) {
        [cover removeFromSuperview];
    }];
}

#pragma mark Body

// The post's body moves here from the comments header, as Apollo built it:
// its text (Apollo's own markdown node, so the fonts, text size, spoilers,
// tables, inline pictures and link taps are the post's), under a media post's
// pager when it has one, or an interactive post's live widget. The header leaves it out of its layout meanwhile
// (ApolloMediaHinge) and offers it here each time it lays out; Texture moves
// it back into the header once the header includes it again.

typedef struct { CGSize min; CGSize max; } ApolloDuoPostSizeRange;

// An ASScrollNode with a `link` ivar: the inline-picture code finds a body's
// post by walking up its supernodes for one, as it does in the header.
static Class ApolloDuoPostBodyScrollNodeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class base = objc_getClass("ASScrollNode");
        if (!base) return;
        Class made = objc_allocateClassPair(base, "ApolloDuoPostBodyScrollNode", 0);
        if (!made) { cls = objc_getClass("ApolloDuoPostBodyScrollNode"); return; }
        class_addIvar(made, "link", sizeof(id), (uint8_t)log2(sizeof(id)), "@");
        objc_registerClassPair(made);
        cls = made;
    });
    return cls;
}

static char kApolloDuoPostBodyLinkKey;
static char kApolloDuoPostBodyNodeKey;
// The node holding a media post's pager above its text, and its height as a
// share of the column's width.
static char kApolloDuoPostMediaNodeKey;
static char kApolloDuoPostMediaRatioKey;

typedef struct { NSInteger unit; CGFloat value; } ApolloDuoPostDimension;

static void ApolloDuoPostSetNodeHeight(id node, CGFloat height) {
    id style = ((id (*)(id, SEL))objc_msgSend)(node, @selector(style));
    ApolloDuoPostDimension points = { 1, height };
    if ([style respondsToSelector:@selector(setHeight:)])
        ((void (*)(id, SEL, ApolloDuoPostDimension))objc_msgSend)(style, @selector(setHeight:), points);
}
static NSHashTable<ApolloDuoPostContentViewController *> *sApolloDuoPostBodyColumns;

- (void)installBody {
    Class scrollClass = ApolloDuoPostBodyScrollNodeClass();
    Class insetClass = ApolloClassASInsetLayoutSpec;
    if (!scrollClass || !insetClass) {
        ApolloLog(@"[DuoPostContent] no scroll node class; the body stays in the post");
        return;
    }
    id scroll = [scrollClass new];
    id link = self.link;
    // The runtime ivar doesn't retain; the associated object keeps the post.
    objc_setAssociatedObject(scroll, &kApolloDuoPostBodyLinkKey, link, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar linkIvar = class_getInstanceVariable(scrollClass, "link");
    if (linkIvar) object_setIvar(scroll, linkIvar, link);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(scroll, @selector(setAutomaticallyManagesSubnodes:), YES);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(scroll, @selector(setAutomaticallyManagesContentSize:), YES);
    ((void (*)(id, SEL, NSUInteger))objc_msgSend)(scroll, @selector(setScrollableDirections:),
                                                  UISwipeGestureRecognizerDirectionUp | UISwipeGestureRecognizerDirectionDown);
    // Texture may lay this out off the main thread: it reads the body from
    // the node itself, never from the controller.
    if (self.showsMedia && ApolloClassASDisplayNode) {
        // The first picture's shape, no taller than the column is wide by a
        // fifth (a tall picture fits inside, letterboxed, as on the feed).
        CGSize pixels = self.feed.items.firstObject.pixelSize;
        CGFloat ratio = pixels.width > 0 && pixels.height > 0 ? pixels.height / pixels.width : 0.75;
        id media = [ApolloClassASDisplayNode new];
        // Only keeps the space; a layer, so it never takes the pager's touches.
        ((void (*)(id, SEL, BOOL))objc_msgSend)(media, @selector(setLayerBacked:), YES);
        objc_setAssociatedObject(scroll, &kApolloDuoPostMediaNodeKey, media, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scroll, &kApolloDuoPostMediaRatioKey, @(MIN(MAX(ratio, 0.4), 1.2)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.mediaRatio = MIN(MAX(ratio, 0.4), 1.2);
    }
    id (^spec)(id, ApolloDuoPostSizeRange) = ^id(id node, ApolloDuoPostSizeRange range) {
        id body = objc_getAssociatedObject(node, &kApolloDuoPostBodyNodeKey);
        id media = objc_getAssociatedObject(node, &kApolloDuoPostMediaNodeKey);
        Class stackClass = ApolloClassASStackLayoutSpec;
        NSMutableArray *children = [NSMutableArray arrayWithCapacity:2];
        if (media) {
            CGFloat width = isfinite(range.max.width) ? range.max.width : 0;
            ApolloDuoPostSetNodeHeight(media, round(width * [objc_getAssociatedObject(node, &kApolloDuoPostMediaRatioKey) doubleValue]));
            [children addObject:media];
        }
        if (body) {
            // A widget runs edge to edge, as in the post; text gets the margins.
            BOOL text = ApolloClassMarkdownNode && [body isKindOfClass:ApolloClassMarkdownNode];
            UIEdgeInsets insets = text ? UIEdgeInsetsMake(16, 16, 24, 16) : UIEdgeInsetsMake(12, 0, 24, 0);
            [children addObject:((id (*)(id, SEL, UIEdgeInsets, id))objc_msgSend)(insetClass,
                @selector(insetLayoutSpecWithInsets:child:), insets, body)];
        }
        if (!stackClass) return children.firstObject;
        // Vertical, from the top, stretched to the column's width.
        return ((id (*)(id, SEL, unsigned char, CGFloat, unsigned char, unsigned char, NSArray *))objc_msgSend)(stackClass,
            @selector(stackLayoutSpecWithDirection:spacing:justifyContent:alignItems:children:), 0, 0, 0, 3, children);
    };
    ((void (*)(id, SEL, id))objc_msgSend)(scroll, @selector(setLayoutSpecBlock:), spec);
    UIView *view = ((UIView *(*)(id, SEL))objc_msgSend)(scroll, @selector(view));
    view.frame = self.view.bounds;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.backgroundColor = UIColor.clearColor;
    if ([view isKindOfClass:UIScrollView.class]) ((UIScrollView *)view).alwaysBounceVertical = YES;
    [self.view insertSubview:view atIndex:0];
    self.bodyScrollNode = scroll;
    if (self.mediaRatio > 0) {
        // The pager sits over the space the media node keeps at the top of
        // the scroll, in a view sized here: Texture's views don't resize
        // plain subviews, and the pager lays out for the size it is given.
        UIView *mediaView = [UIView new];
        mediaView.backgroundColor = UIColor.blackColor;
        mediaView.clipsToBounds = YES;
        [view addSubview:mediaView];
        self.mediaHost = mediaView;
        [self layoutMediaHost];
    }
    if (!sApolloDuoPostBodyColumns) sApolloDuoPostBodyColumns = [NSHashTable weakObjectsHashTable];
    [sApolloDuoPostBodyColumns addObject:self];
    ApolloLog(@"[DuoPostContent] waiting for the post's body");
}

- (void)layoutMediaHost {
    UIView *mediaView = self.mediaHost;
    if (!mediaView || mediaView == self.view) return;
    CGFloat width = CGRectGetWidth(self.view.bounds);
    CGRect frame = CGRectMake(0, 0, width, round(width * self.mediaRatio));
    if (!CGRectEqualToRect(mediaView.frame, frame)) mediaView.frame = frame;
}

- (void)adoptBody:(id)body {
    id scroll = self.bodyScrollNode;
    if (!scroll) return;
    id current = objc_getAssociatedObject(scroll, &kApolloDuoPostBodyNodeKey);
    if (current != body) {
        objc_setAssociatedObject(scroll, &kApolloDuoPostBodyNodeKey, body, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ApolloLog(@"[DuoPostContent] showing the post's %@", ApolloClassMarkdownNode
                  && [body isKindOfClass:ApolloClassMarkdownNode] ? @"text" : @"interactive widget");
    }
    // Also for the same body: a widget's height is set on it while the header
    // lays out, which re-measures nothing here by itself.
    ((void (*)(id, SEL))objc_msgSend)(scroll, @selector(setNeedsLayout));
}

- (void)releaseBody {
    id scroll = self.bodyScrollNode;
    if (!scroll) return;
    id body = objc_getAssociatedObject(scroll, &kApolloDuoPostBodyNodeKey);
    objc_setAssociatedObject(scroll, &kApolloDuoPostBodyNodeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (body && [body respondsToSelector:@selector(supernode)]
        && ((id (*)(id, SEL))objc_msgSend)(body, @selector(supernode)) == scroll) {
        ((void (*)(id, SEL))objc_msgSend)(body, @selector(removeFromSupernode));
        ApolloLog(@"[DuoPostContent] handed the body back to the post");
    }
}

#pragma mark Web

// Apollo's in-app browser is Safari's own view controller; the column embeds
// the same, with Safari's toolbar and Reader. It enters Reader by itself, as
// Apollo's does, when Settings > General > Safari > Always Use Reader Mode is on.
- (void)installSafari {
    SFSafariViewControllerConfiguration *configuration = [SFSafariViewControllerConfiguration new];
    configuration.entersReaderIfAvailable = [NSUserDefaults.standardUserDefaults boolForKey:UDKeyAlwaysUseReaderMode];
    SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:self.pageURL configuration:configuration];
    safari.delegate = self;
    [self addChildViewController:safari];
    safari.view.frame = self.view.bounds;
    safari.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view insertSubview:safari.view atIndex:0];
    [safari didMoveToParentViewController:self];
    self.safari = safari;
    ApolloLog(@"[DuoPostContent] loading the post's page in Safari (reader %d)", configuration.entersReaderIfAvailable);
}

// Safari's close button closes the page, not the post: the column goes back
// to the link's preview and its Load Page button, as Tap to Load starts.
- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller {
    SFSafariViewController *safari = self.safari;
    if (!safari || controller != safari) return;
    self.safari = nil;
    [self installLinkPreview];
    UIView *preview = self.linkPreview;
    [self.view insertSubview:preview aboveSubview:safari.view];
    preview.alpha = 0;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2 animations:^{
        preview.alpha = 1;
    } completion:^(__unused BOOL finished) {
        [safari willMoveToParentViewController:nil];
        [safari.view removeFromSuperview];
        [safari removeFromParentViewController];
    }];
    ApolloLog(@"[DuoPostContent] closed the page; showing the link's preview");
}

// The picture Reddit made of the page, as a large-thumbnail card shows it:
// the smallest of its sizes that fills `pixelWidth`, else the largest, with
// its size in pixels. nil when Reddit has none.
static NSURL *ApolloDuoPostPreviewPicture(id link, CGFloat pixelWidth, CGSize *sizeOut) {
    id media = ApolloDuoPostObject(link, @selector(previewMedia));
    if (!media) return nil;
    NSMutableArray *candidates = [NSMutableArray array];
    id images = ApolloDuoPostObject(media, @selector(images));
    if ([images isKindOfClass:NSArray.class]) [candidates addObjectsFromArray:images];
    id source = ApolloDuoPostObject(media, @selector(sourceImage));
    if (source) [candidates addObject:source];
    NSURL *best = nil, *largest = nil;
    CGSize bestSize = CGSizeZero, largestSize = CGSizeZero;
    for (id item in candidates) {
        NSURL *url = ApolloDuoPostObject(item, @selector(URL));
        if (![url isKindOfClass:NSURL.class] || ![item respondsToSelector:@selector(width)]
            || ![item respondsToSelector:@selector(height)]) continue;
        CGFloat width = ((double (*)(id, SEL))objc_msgSend)(item, @selector(width));
        CGFloat height = ((double (*)(id, SEL))objc_msgSend)(item, @selector(height));
        if (width <= 0 || height <= 0) continue;
        if (width > largestSize.width) {
            largest = url;
            largestSize = CGSizeMake(width, height);
        }
        if (width >= pixelWidth && (!best || width < bestSize.width)) {
            best = url;
            bestSize = CGSizeMake(width, height);
        }
    }
    if (sizeOut) *sizeOut = best ? bestSize : largestSize;
    return best ?: largest;
}

// The address as the card's link bar reads it: the host without "www.", then
// the rest of the address dimmed.
static NSAttributedString *ApolloDuoPostLinkBarText(NSURL *url, UIFont *font) {
    NSString *host = url.host ?: url.absoluteString ?: @"";
    if ([host.lowercaseString hasPrefix:@"www."]) host = [host substringFromIndex:4];
    NSString *path = url.path ?: @"";
    if ([path isEqualToString:@"/"]) path = @"";
    UIFont *bold = [UIFont systemFontOfSize:font.pointSize weight:UIFontWeightSemibold];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:host attributes:@{
        NSFontAttributeName: bold, NSForegroundColorAttributeName: UIColor.whiteColor}];
    if (path.length) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:path attributes:@{
            NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.65]}]];
    }
    return text;
}

// Tap to Load (Settings > Features > iPhone Duo > Link Posts): the post's
// headline over its preview picture, with the address in a bar along the
// picture's foot, as a large-thumbnail card shows a link post. A tap anywhere
// on it loads the page.
- (void)installLinkPreview {
    id link = self.link;
    UIColor *accent = ApolloThemeAccentColor() ?: self.view.tintColor ?: UIColor.systemBlueColor;
    UIView *preview = [[UIView alloc] initWithFrame:self.view.bounds];
    preview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UILabel *headline = [UILabel new];
    NSString *title = ApolloDuoPostObject(link, @selector(title));
    headline.text = [title isKindOfClass:NSString.class] ? title : nil;
    UIFontDescriptor *titleDescriptor = [[UIFontDescriptor preferredFontDescriptorWithTextStyle:UIFontTextStyleTitle2]
        fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
    headline.font = [UIFont fontWithDescriptor:titleDescriptor size:0];
    headline.adjustsFontForContentSizeCategory = YES;
    headline.textColor = ApolloThemeRuntimeColor(ApolloThemeTokenLabel) ?: UIColor.labelColor;
    headline.numberOfLines = 5;
    headline.lineBreakMode = NSLineBreakByTruncatingTail;

    UIView *card = [UIView new];
    card.backgroundColor = ApolloThemeRuntimeColor(ApolloThemeTokenSecondaryFill) ?: UIColor.secondarySystemFillColor;
    card.layer.cornerRadius = 12;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    UIImageView *picture = [UIImageView new];
    picture.contentMode = UIViewContentModeScaleAspectFill;
    picture.clipsToBounds = YES;
    picture.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:picture];

    UIVisualEffectView *bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:bar];
    UIImageView *compass = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"safari"]];
    compass.tintColor = UIColor.whiteColor;
    compass.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleSubheadline];
    UILabel *address = [UILabel new];
    UIFont *addressFont = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    address.attributedText = ApolloDuoPostLinkBarText(self.pageURL, addressFont);
    address.lineBreakMode = NSLineBreakByTruncatingTail;
    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [UIColor colorWithWhite:1 alpha:0.65];
    chevron.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote
                                                                                            scale:UIImageSymbolScaleSmall];
    for (UIView *icon in @[compass, chevron]) {
        [icon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [icon setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    }
    UIStackView *barRow = [[UIStackView alloc] initWithArrangedSubviews:@[compass, address, chevron]];
    barRow.axis = UILayoutConstraintAxisHorizontal;
    barRow.alignment = UIStackViewAlignmentCenter;
    barRow.spacing = 8;
    barRow.translatesAutoresizingMaskIntoConstraints = NO;
    [bar.contentView addSubview:barRow];

    // The Duo runs iOS 27; the plain button only keeps the iOS 14 build honest.
    UIButton *load = nil;
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *loadConfiguration = [UIButtonConfiguration tintedButtonConfiguration];
        loadConfiguration.title = @"Load Page";
        loadConfiguration.image = [UIImage systemImageNamed:@"arrow.down.circle"];
        loadConfiguration.imagePadding = 6;
        loadConfiguration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        loadConfiguration.baseForegroundColor = accent;
        loadConfiguration.baseBackgroundColor = accent;
        load = [UIButton buttonWithConfiguration:loadConfiguration primaryAction:nil];
    } else {
        load = [UIButton buttonWithType:UIButtonTypeSystem];
        [load setTitle:@"Load Page" forState:UIControlStateNormal];
        load.tintColor = accent;
    }
    [load addTarget:self action:@selector(loadLinkPreview) forControlEvents:UIControlEventPrimaryActionTriggered];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[headline, card, load]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 14;
    [stack setCustomSpacing:18 afterView:card];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [preview addSubview:stack];
    load.translatesAutoresizingMaskIntoConstraints = NO;

    // With no picture the card is the link bar alone.
    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize pictureSize = CGSizeZero;
    NSURL *pictureURL = ApolloDuoPostPreviewPicture(link, 560 * scale, &pictureSize);
    BOOL hasPicture = pictureURL != nil;
    // Very tall or very wide pictures are cropped, as the card crops them.
    CGFloat ratio = hasPicture ? MIN(MAX(pictureSize.height / pictureSize.width, 0.4), 1.25) : 0;
    UILayoutGuide *margins = preview.layoutMarginsGuide;
    preview.layoutMargins = UIEdgeInsetsMake(24, 24, 24, 24);
    NSLayoutConstraint *pictureShape = [picture.heightAnchor constraintEqualToAnchor:picture.widthAnchor multiplier:ratio];
    pictureShape.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToAnchor:margins.widthAnchor];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:margins.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:margins.centerYAnchor],
        [stack.topAnchor constraintGreaterThanOrEqualToAnchor:margins.topAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:margins.widthAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:560],
        preferredWidth,
        [picture.topAnchor constraintEqualToAnchor:card.topAnchor],
        [picture.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [picture.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [picture.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        pictureShape,
        [bar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [barRow.topAnchor constraintEqualToAnchor:bar.contentView.topAnchor constant:11],
        [barRow.bottomAnchor constraintEqualToAnchor:bar.contentView.bottomAnchor constant:-11],
        [barRow.leadingAnchor constraintEqualToAnchor:bar.contentView.leadingAnchor constant:12],
        [barRow.trailingAnchor constraintEqualToAnchor:bar.contentView.trailingAnchor constant:-12],
        [load.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    // A tall picture gives way before the headline and button do.
    [picture setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [headline setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [load setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];

    card.isAccessibilityElement = YES;
    card.accessibilityLabel = [NSString stringWithFormat:@"Link, %@", address.attributedText.string];
    card.accessibilityTraits = UIAccessibilityTraitLink;
    card.accessibilityHint = @"Loads the page";
    [card addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(loadLinkPreview)]];
    [self.view insertSubview:preview atIndex:0];
    self.linkPreview = preview;

    if (hasPicture) {
        // Full size: the grid's thumbnail tier is too small for the card.
        self.linkPreviewRequest = [ApolloGalleryImageLoader.sharedLoader loadImageAtURL:pictureURL progress:nil
                                                                             completion:^(ApolloGalleryDecodedImage *decoded, __unused NSData *data) {
            picture.image = decoded.image;
        }];
    }
    ApolloLog(@"[DuoPostContent] showing the link's preview until tapped (picture %d)", hasPicture);
}

- (void)loadLinkPreview {
    UIView *preview = self.linkPreview;
    if (!preview || self.safari) return;
    self.linkPreview = nil;
    [self.linkPreviewRequest cancel];
    self.linkPreviewRequest = nil;
    [self installSafari];
    [self.view bringSubviewToFront:preview];
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2 animations:^{
        preview.alpha = 0;
    } completion:^(__unused BOOL finished) {
        [preview removeFromSuperview];
    }];
}

#pragma mark Back

- (void)edgePanned:(UIPanGestureRecognizer *)pan {
    ApolloFullFrameRateFollowGesture(pan, 0.5);
    if (self.edgeBack) self.edgeBack(pan);
}

// The same strip the Duo's Back swipe uses on a page. Over media a rightward
// swipe anywhere goes Back, as it does across a post's comments, unless the
// media takes it (paging back through an album, a zoomed picture, the video
// controls). A page in Safari keeps its touches in Safari's own process; the
// only ones the column sees start in the 24pt strip Safari leaves to the app
// along its leading edge.
static const CGFloat kApolloDuoPostContentBackStrip = 28;

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (gesture != self.edgePan) return YES;
    if (!self.edgeBack) return NO;
    if ([touch locationInView:self.view].x <= kApolloDuoPostContentBackStrip) return YES;
    return (self.showsMedia || self.linkPreview) && ![touch.view isKindOfClass:UIControl.class];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture != self.edgePan) return YES;
    CGPoint velocity = [self.edgePan velocityInView:self.view];
    if (velocity.x <= 0 || fabs(velocity.x) <= fabs(velocity.y)) return NO;
    CGPoint start = [self.edgePan locationInView:self.view];
    start.x -= [self.edgePan translationInView:self.view].x;
    if (start.x <= kApolloDuoPostContentBackStrip) return YES;
    return !self.viewer || ![self.viewer ownsRightwardDragAtPoint:[self.view convertPoint:start toView:self.viewer.view]];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return gesture == self.edgePan && other != gesture && [other.view isDescendantOfView:self.view]
        && [other isKindOfClass:UIPanGestureRecognizer.class];
}

#pragma mark Playback

- (void)continueFromPlayer:(AVPlayer *)player {
    self.feedPlayer = player;
    self.feedPlayerItem = player.currentItem;
    self.feedPlaybackTime = player.currentItem ? player.currentTime : kCMTimeInvalid;
    if (CMTIME_IS_VALID(self.feedPlaybackTime))
        ApolloLog(@"[DuoPostContent] continuing the card's video at %.1fs", CMTimeGetSeconds(self.feedPlaybackTime));
}

- (void)pausePlayback {
    // The card's player picks up from here when the post closes.
    CMTime time = self.viewer.currentPlaybackTime;
    AVPlayer *feedPlayer = self.feedPlayer;
    if (feedPlayer && feedPlayer.currentItem == self.feedPlayerItem && CMTIME_IS_VALID(time) && CMTimeGetSeconds(time) > 0) {
        [feedPlayer seekToTime:time toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    }
    [self.viewer pausePlayback];
}

- (void)cancelEdgeBack {
    // Turning an active recognizer off ends it as cancelled, so the Back it
    // drives settles before the column leaves the screen.
    if (self.edgePan.state != UIGestureRecognizerStateBegan && self.edgePan.state != UIGestureRecognizerStateChanged) return;
    self.edgePan.enabled = NO;
    self.edgePan.enabled = YES;
    ApolloLog(@"[DuoPostContent] cancelled the column's Back swipe before it left");
}

@end

void ApolloDuoPostContentOfferBody(id link, id body) {
    if (!link || !body) return;
    __weak id weakLink = link, weakBody = body;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strongLink = weakLink, strongBody = weakBody;
        if (!strongLink || !strongBody) return;
        for (ApolloDuoPostContentViewController *column in sApolloDuoPostBodyColumns.allObjects) {
            if (column.link == strongLink) [column adoptBody:strongBody];
        }
    });
}

void ApolloDuoPostContentReleaseBody(id link) {
    if (!link) return;
    for (ApolloDuoPostContentViewController *column in sApolloDuoPostBodyColumns.allObjects) {
        if (column.link == link) [column releaseBody];
    }
}
