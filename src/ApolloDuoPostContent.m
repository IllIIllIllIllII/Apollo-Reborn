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
#import "ApolloDuoSplitView.h"
#import "ApolloCommon.h"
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

// A text post's pictures, which Reddit lists in its media_metadata, as a
// gallery in the order its text shows them. Emotes and GIPHY embeds (ids with
// a "|") stay in the text. nil for anything else.
static NSDictionary *ApolloDuoPostTextPicturesAsGallery(NSDictionary *post, id link) {
    if (!ApolloDuoPostIsSelf(link) || [post[@"is_gallery"] boolValue]) return nil;
    NSDictionary *metadata = post[@"media_metadata"];
    if (![metadata isKindOfClass:NSDictionary.class] || !metadata.count) return nil;
    NSMutableArray<NSString *> *pictures = [NSMutableArray array];
    for (id mediaID in metadata) {
        if (![mediaID isKindOfClass:NSString.class] || ![mediaID length] || [mediaID containsString:@"|"]) continue;
        NSDictionary *media = metadata[mediaID];
        NSString *kind = [media isKindOfClass:NSDictionary.class] ? media[@"e"] : nil;
        if ([kind isEqual:@"Image"] || [kind isEqual:@"AnimatedImage"]) [pictures addObject:mediaID];
    }
    if (!pictures.count) return nil;
    // The text names each picture by its id (in a preview.redd.it address or a
    // bare image reference); one it doesn't name goes last.
    NSString *text = ApolloDuoPostObject(link, @selector(selfText));
    if (![text isKindOfClass:NSString.class]) text = @"";
    [pictures sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger first = [text rangeOfString:a].location, second = [text rangeOfString:b].location;
        if (first != second) return first < second ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    NSMutableArray<NSDictionary *> *order = [NSMutableArray arrayWithCapacity:pictures.count];
    for (NSString *mediaID in pictures) [order addObject:@{@"media_id": mediaID}];
    NSMutableDictionary *gallery = [post mutableCopy];
    gallery[@"is_gallery"] = @YES;
    gallery[@"gallery_data"] = @{@"items": order};
    return gallery;
}

// The post's media as Gallery View items, from the JSON Apollo parsed it from:
// one item for an image, video or GIF, one per picture for a gallery or a
// text post's pictures.
static ApolloGalleryFeed *ApolloDuoPostMediaFeed(id link) {
    NSDictionary *post = link ? ApolloGallerySourcePostForLink(link) : nil;
    if (!post) return nil;
    post = ApolloDuoPostTextPicturesAsGallery(post, link) ?: post;
    NSString *subreddit = ApolloDuoPostObject(link, @selector(subreddit));
    ApolloGalleryFeed *feed = [[ApolloGalleryFeed alloc]
        initWithSubreddit:[subreddit isKindOfClass:NSString.class] ? subreddit : @""];
    // No cursor: the feed is complete as seeded and never loads a page.
    BOOL seeded = [feed seedFromListing:@{@"children": @[@{@"kind": @"t3", @"data": post}], @"after": NSNull.null}];
    return seeded && feed.items.count ? feed : nil;
}

// A text post with words to read (a poll with no text has none).
static BOOL ApolloDuoPostHasText(id link) {
    if (!ApolloDuoPostIsSelf(link)) return NO;
    NSString *text = ApolloDuoPostObject(link, @selector(selfText));
    return [text isKindOfClass:NSString.class]
        && [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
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

@interface ApolloDuoPostContentViewController () <SFSafariViewControllerDelegate, UIGestureRecognizerDelegate, UITextViewDelegate>
@property(nonatomic, strong) UIPanGestureRecognizer *edgePan;
@property(nonatomic, weak, readwrite) id link;
@property(nonatomic, readwrite) BOOL showsMedia;
@property(nonatomic, strong) ApolloGalleryFeed *feed;
@property(nonatomic, strong) ApolloGalleryImageViewer *viewer;
@property(nonatomic, strong) UIView *cover;
@property(nonatomic, strong) ApolloGalleryImageRequest *coverRequest;
@property(nonatomic, strong) NSURL *pageURL;
@property(nonatomic, strong) SFSafariViewController *safari;
// A text post's title and text.
@property(nonatomic) BOOL showsText;
@property(nonatomic, strong) UITextView *textView;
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
@end

@implementation ApolloDuoPostContentViewController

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
    content.showsText = !content.feed && !content.pageURL && kind == ApolloDuoPostContentKindText;
    if (!content.feed && !content.pageURL && !content.showsText) return nil;
    return content;
}

- (void)dealloc {
    [_coverRequest cancel];
    [_linkPreviewRequest cancel];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.clipsToBounds = YES;
    if (self.showsMedia) {
        self.view.backgroundColor = UIColor.blackColor;
        ApolloGalleryItem *first = self.feed.items.firstObject;
        // Apollo blurs NSFW (per the account and Tag Filters) and spoiler media
        // until it is tapped; the column does the same before playing anything.
        if (first.shouldBlurThumbnail) [self installCover:first];
        else [self embedViewer];
    } else if (self.showsText) {
        self.view.backgroundColor = ApolloThemePageBackgroundColor() ?: UIColor.systemBackgroundColor;
        [self installText];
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
    viewer.view.frame = self.view.bounds;
    viewer.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view insertSubview:viewer.view atIndex:0];
    [viewer didMoveToParentViewController:self];
    self.viewer = viewer;
    ApolloLog(@"[DuoPostContent] showing %lu media item(s)", (unsigned long)self.feed.items.count);
}

- (void)installCover:(ApolloGalleryItem *)item {
    UIView *cover = [[UIView alloc] initWithFrame:self.view.bounds];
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
    [self.view addSubview:cover];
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
    [self.view bringSubviewToFront:cover];
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.2 animations:^{
        cover.alpha = 0;
    } completion:^(__unused BOOL finished) {
        [cover removeFromSuperview];
    }];
}

#pragma mark Text

// Reddit's HTML for the text, entity-escaped as the API sends it, read into
// attributed text with the reading font and the theme's colors. Its sizes are
// relative to the HTML reader's 12pt body, so headings stay larger. nil when
// there is no HTML (the plain text shows instead).
static NSAttributedString *ApolloDuoPostTextBody(id link, UIFont *bodyFont, UIColor *textColor) {
    NSString *html = ApolloDuoPostObject(link, @selector(selfTextHTML));
    if (![html isKindOfClass:NSString.class] || !html.length) return nil;
    if ([html hasPrefix:@"&lt;"]) {
        NSArray<NSArray<NSString *> *> *entities = @[@[@"&lt;", @"<"], @[@"&gt;", @">"], @[@"&quot;", @"\""],
                                                     @[@"&#39;", @"'"], @[@"&amp;", @"&"]];
        for (NSArray<NSString *> *pair in entities) html = [html stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
    }
    NSData *data = [html dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *options = @{NSDocumentTypeDocumentAttribute: NSHTMLTextDocumentType,
                              NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding)};
    NSMutableAttributedString *body = [[NSMutableAttributedString alloc] initWithData:data options:options
                                                                   documentAttributes:nil error:nil];
    if (!body.length) return nil;
    // The reader ends with paragraph breaks that leave a gap under the text.
    while (body.length && [NSCharacterSet.newlineCharacterSet characterIsMember:[body.string characterAtIndex:body.length - 1]])
        [body deleteCharactersInRange:NSMakeRange(body.length - 1, 1)];
    NSRange all = NSMakeRange(0, body.length);
    [body enumerateAttribute:NSFontAttributeName inRange:all options:0 usingBlock:^(UIFont *font, NSRange range, __unused BOOL *stop) {
        CGFloat size = round(bodyFont.pointSize * (font ? font.pointSize : 12) / 12);
        UIFontDescriptorSymbolicTraits traits = font.fontDescriptor.symbolicTraits
            & (UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic | UIFontDescriptorTraitMonoSpace);
        UIFont *styled = (traits & UIFontDescriptorTraitMonoSpace)
            ? [UIFont monospacedSystemFontOfSize:size * 0.9 weight:UIFontWeightRegular]
            : [bodyFont fontWithSize:size];
        UIFontDescriptor *descriptor = [styled.fontDescriptor fontDescriptorWithSymbolicTraits:
            styled.fontDescriptor.symbolicTraits | (traits & (UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))];
        [body addAttribute:NSFontAttributeName value:descriptor ? [UIFont fontWithDescriptor:descriptor size:size] : styled range:range];
    }];
    [body removeAttribute:NSForegroundColorAttributeName range:all];
    [body removeAttribute:NSBackgroundColorAttributeName range:all];
    [body addAttribute:NSForegroundColorAttributeName value:textColor range:all];
    return body;
}

// The post's title and text, scrolling on its own beside the comments. The
// comments header leaves the text out meanwhile (ApolloMediaHinge).
- (void)installText {
    id link = self.link;
    UIColor *textColor = ApolloThemeRuntimeColor(ApolloThemeTokenLabel) ?: UIColor.labelColor;
    UIFont *bodyFont = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIFont *titleFont = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle3];
    UIFontDescriptor *bold = [titleFont.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
    if (bold) titleFont = [UIFont fontWithDescriptor:bold size:titleFont.pointSize];

    NSMutableAttributedString *text = [NSMutableAttributedString new];
    NSString *title = ApolloDuoPostObject(link, @selector(title));
    if ([title isKindOfClass:NSString.class] && title.length) {
        NSMutableParagraphStyle *titleStyle = [NSMutableParagraphStyle new];
        titleStyle.paragraphSpacing = 12;
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:[title stringByAppendingString:@"\n"] attributes:@{
            NSFontAttributeName: titleFont, NSForegroundColorAttributeName: textColor, NSParagraphStyleAttributeName: titleStyle}]];
    }
    NSAttributedString *body = ApolloDuoPostTextBody(link, bodyFont, textColor);
    if (!body) {
        NSString *plain = ApolloDuoPostObject(link, @selector(selfText));
        body = [[NSAttributedString alloc] initWithString:[plain isKindOfClass:NSString.class] ? plain : @"" attributes:@{
            NSFontAttributeName: bodyFont, NSForegroundColorAttributeName: textColor}];
    }
    [text appendAttributedString:body];

    UITextView *textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    textView.editable = NO;
    textView.selectable = YES;
    textView.backgroundColor = UIColor.clearColor;
    textView.alwaysBounceVertical = YES;
    textView.adjustsFontForContentSizeCategory = NO;
    textView.textContainerInset = UIEdgeInsetsMake(16, 16, 24, 16);
    textView.linkTextAttributes = @{NSForegroundColorAttributeName:
        ApolloThemeRuntimeColor(ApolloThemeTokenLink) ?: ApolloThemeAccentColor() ?: self.view.tintColor};
    textView.attributedText = text;
    textView.delegate = self;
    [self.view insertSubview:textView atIndex:0];
    self.textView = textView;
    ApolloLog(@"[DuoPostContent] showing the post's text (%lu characters)", (unsigned long)text.length);
}

// A link in the text opens as it would in the post: Reddit's through Apollo's
// router (onto this post's stack), anything else in the in-app browser.
- (void)openTextLink:(NSURL *)url {
    if (!url) return;
    NSString *host = url.host.lowercaseString;
    BOOL reddit = [host isEqualToString:@"reddit.com"] || [host hasSuffix:@".reddit.com"]
        || [host isEqualToString:@"redd.it"] || [host hasSuffix:@".redd.it"];
    if (!url.host.length && [url.path hasPrefix:@"/"]) {
        url = [NSURL URLWithString:url.absoluteString relativeToURL:[NSURL URLWithString:@"https://www.reddit.com"]].absoluteURL;
        reddit = url != nil;
    }
    if (!url) return;
    if (reddit) {
        ApolloDuoSplitNoteLinkSource(self.textView);
        if (ApolloRouteURLThroughApp(url)) return;
    }
    ApolloPresentWebURLFromViewController(self, url);
}

- (UIAction *)textView:(UITextView *)textView primaryActionForTextItem:(UITextItem *)textItem
         defaultAction:(UIAction *)defaultAction API_AVAILABLE(ios(17.0)) {
    if (textItem.contentType != UITextItemContentTypeLink) return defaultAction;
    NSURL *url = textItem.link;
    __weak ApolloDuoPostContentViewController *weakSelf = self;
    return [UIAction actionWithHandler:^(__unused UIAction *action) { [weakSelf openTextLink:url]; }];
}

- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)url inRange:(NSRange)range
     interaction:(UITextItemInteraction)interaction {
    if (interaction != UITextItemInteractionInvokeDefaultAction) return YES;
    [self openTextLink:url];
    return NO;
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
