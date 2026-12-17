#import "ApolloDuoAccountSidebar.h"
#import "ApolloDuoAccountNavigation.h"
#import "ApolloDuoPaneDrag.h"
#import "ApolloThemeRuntime.h"
#import "ApolloFrameRate.h"
#import "ApolloCommon.h"
#import <objc/message.h>

@interface ApolloDuoAccountSidebar () <UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegate>
- (void)escape;
- (void)activateTab;
- (void)viewProfile;
@end

static CGFloat ApolloDuoLerp(CGFloat from, CGFloat to, CGFloat progress) {
    return from + (to - from) * progress;
}

static CGRect ApolloDuoLerpRect(CGRect from, CGRect to, CGFloat progress) {
    return CGRectMake(ApolloDuoLerp(CGRectGetMinX(from), CGRectGetMinX(to), progress),
                      ApolloDuoLerp(CGRectGetMinY(from), CGRectGetMinY(to), progress),
                      ApolloDuoLerp(CGRectGetWidth(from), CGRectGetWidth(to), progress),
                      ApolloDuoLerp(CGRectGetHeight(from), CGRectGetHeight(to), progress));
}

static CGFloat ApolloDuoClamp01(CGFloat value) {
    return value < 0 ? 0 : value > 1 ? 1 : value;
}

// SF Symbols for Apollo's profile sections. A section without one keeps
// Apollo's own icon.
static NSString *ApolloDuoAccountSidebarSymbol(NSString *title) {
    static NSDictionary<NSString *, NSString *> *symbols;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        symbols = @{
            @"Posts": @"doc.text",
            @"Comments": @"bubble.left",
            @"Saved": @"bookmark",
            @"Upvoted": @"arrow.up",
            @"Downvoted": @"arrow.down",
            @"Hidden": @"eye.slash",
            @"Hidden & Deleted": @"archivebox",
            @"Recently Read": @"clock.arrow.circlepath",
            @"Friends": @"person.2",
            @"Multireddits": @"square.stack",
            @"Trophies": @"trophy",
            @"Moderator Zone": @"shield.lefthalf.filled",
        };
    });
    return symbols[title];
}

// The tab takes touches only where it shows; as a panel, everywhere. Escape
// (VoiceOver's scrub, a keyboard's Escape) closes the panel.
@interface ApolloDuoAccountSidebarGlass : UIVisualEffectView
@property(nonatomic, weak) ApolloDuoAccountSidebar *owner;
@property(nonatomic) BOOL tabMode;
@property(nonatomic) CGRect touchRect;
@end

@implementation ApolloDuoAccountSidebarGlass
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.tabMode && !CGRectContainsPoint(self.touchRect, point)) return nil;
    return [super hitTest:point withEvent:event];
}
- (BOOL)accessibilityPerformEscape {
    [self.owner escape];
    return YES;
}
- (BOOL)accessibilityActivate {
    if (!self.tabMode) return NO;
    [self.owner activateTab];
    return YES;
}
- (CGRect)accessibilityFrame {
    if (!self.tabMode || !self.window) return [super accessibilityFrame];
    return UIAccessibilityConvertFrameToScreenCoordinates(self.touchRect, self);
}
@end

// A hairline between groups of rows.
@interface ApolloDuoAccountSidebarDivider : UICollectionReusableView
@end

@implementation ApolloDuoAccountSidebarDivider
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        UIView *line = [UIView new];
        line.translatesAutoresizingMaskIntoConstraints = NO;
        line.backgroundColor = UIColor.separatorColor;
        [self addSubview:line];
        CGFloat hairline = 0.5;
        [NSLayoutConstraint activateConstraints:@[
            [line.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
            [line.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
            [line.topAnchor constraintEqualToAnchor:self.topAnchor constant:6],
            [line.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
            [line.heightAnchor constraintEqualToConstant:hairline],
        ]];
        self.isAccessibilityElement = NO;
    }
    return self;
}
@end

@implementation ApolloDuoAccountSidebar {
    UIControl *_scrim;
    ApolloDuoAccountSidebarGlass *_glass;
    UIImageView *_avatarView;
    UIImageView *_chevron;
    UIView *_panelContent;
    UIControl *_identity;
    UIView *_identityFill;
    UIView *_avatarSlot;
    UILabel *_nameLabel;
    UILabel *_viewProfileLabel;
    UIImageView *_identityChevron;
    UICollectionView *_collection;
    UICollectionViewCellRegistration *_cellRegistration;
    UICollectionViewSupplementaryRegistration *_dividerRegistration;
    UILongPressGestureRecognizer *_press;
    UIPanGestureRecognizer *_pan;
    UIViewPropertyAnimator *_animator;
    ApolloDuoAccountSidebarGeometry _geometry;
    CGRect _layoutBounds;
    UIEdgeInsets _layoutInsets;
    CGFloat _layoutScale;
    BOOL _hasGeometry;
    BOOL _rtl;
    // 0 is the tab, 1 the panel.
    CGFloat _progress;
    CGFloat _dragStart;
    BOOL _dragging;
    BOOL _pressed;
    BOOL _tabShown;
    // The avatar's place in the open panel, in container coordinates.
    CGRect _openAvatarFrame;
    CGFloat _appliedRadius;
}

- (instancetype)initWithContainer:(UIView *)container {
    if ((self = [super init])) {
        _container = container;
        _groups = @[];
        _appliedRadius = -1;
        [self buildViews];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(transparencyChanged:)
                                                     name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                     name:@"com.christianselig.ApolloSpecificThemeChanged" object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_animator stopAnimation:YES];
    [_scrim removeFromSuperview];
    [_glass removeFromSuperview];
}

#pragma mark - Views

- (void)buildViews {
    UIView *container = self.container;
    _scrim = [UIControl new];
    _scrim.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return [UIColor colorWithWhite:0 alpha:traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.28 : 0.14];
    }];
    _scrim.alpha = 0;
    _scrim.userInteractionEnabled = NO;
    _scrim.accessibilityElementsHidden = YES;
    [_scrim addTarget:self action:@selector(scrimTapped) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:_scrim];

    _glass = [[ApolloDuoAccountSidebarGlass alloc] initWithEffect:nil];
    _glass.owner = self;
    _glass.clipsToBounds = YES;
    _glass.alpha = 0;
    _glass.tabMode = YES;
    _glass.isAccessibilityElement = YES;
    _glass.accessibilityTraits = UIAccessibilityTraitButton;
    _glass.accessibilityLabel = @"Profile Sidebar";
    _glass.accessibilityHint = @"Shows this profile's sections.";
    __weak ApolloDuoAccountSidebar *weakSelf = self;
    _glass.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:@"View Profile"
        actionHandler:^BOOL(__unused UIAccessibilityCustomAction *action) {
            [weakSelf viewProfile];
            return YES;
        }]];
    [self applyMaterial];
    [container addSubview:_glass];

    // The panel's contents, at the open panel's size; the glass reveals them
    // as it grows.
    _panelContent = [UIView new];
    _panelContent.alpha = 0;
    [_glass.contentView addSubview:_panelContent];

    _identity = [UIControl new];
    _identity.translatesAutoresizingMaskIntoConstraints = NO;
    _identity.isAccessibilityElement = YES;
    _identity.accessibilityTraits = UIAccessibilityTraitButton;
    [_identity addTarget:self action:@selector(identityTapped) forControlEvents:UIControlEventTouchUpInside];
    [_identity addTarget:self action:@selector(identityHighlight) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [_identity addTarget:self action:@selector(identityUnhighlight)
         forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [_panelContent addSubview:_identity];

    _identityFill = [UIView new];
    _identityFill.translatesAutoresizingMaskIntoConstraints = NO;
    _identityFill.userInteractionEnabled = NO;
    _identityFill.backgroundColor = UIColor.tertiarySystemFillColor;
    _identityFill.layer.cornerCurve = kCACornerCurveContinuous;
    [_identity addSubview:_identityFill];

    _avatarSlot = [UIView new];
    _avatarSlot.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarSlot.userInteractionEnabled = NO;
    [_identity addSubview:_avatarSlot];

    _nameLabel = [UILabel new];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _nameLabel.adjustsFontForContentSizeCategory = YES;
    _nameLabel.textColor = UIColor.labelColor;
    _nameLabel.numberOfLines = 2;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_identity addSubview:_nameLabel];

    _viewProfileLabel = [UILabel new];
    _viewProfileLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _viewProfileLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _viewProfileLabel.adjustsFontForContentSizeCategory = YES;
    _viewProfileLabel.numberOfLines = 0;
    _viewProfileLabel.text = @"View Profile";
    [_identity addSubview:_viewProfileLabel];

    UIImageSymbolConfiguration *chevronConfiguration =
        [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleFootnote scale:UIImageSymbolScaleMedium];
    chevronConfiguration = [chevronConfiguration configurationByApplyingConfiguration:
        [UIImageSymbolConfiguration configurationWithWeight:UIImageSymbolWeightSemibold]];
    _identityChevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward" withConfiguration:chevronConfiguration]];
    _identityChevron.translatesAutoresizingMaskIntoConstraints = NO;
    _identityChevron.tintColor = UIColor.tertiaryLabelColor;
    _identityChevron.adjustsImageSizeForAccessibilityContentSizeCategory = YES;
    [_identityChevron setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_identityChevron setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_identity addSubview:_identityChevron];

    _collection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:[self makeLayout]];
    _collection.translatesAutoresizingMaskIntoConstraints = NO;
    _collection.backgroundColor = UIColor.clearColor;
    _collection.dataSource = self;
    _collection.delegate = self;
    _collection.alwaysBounceVertical = NO;
    _collection.contentInset = UIEdgeInsetsMake(0, 0, 8, 0);
    [_panelContent addSubview:_collection];

    _cellRegistration = [UICollectionViewCellRegistration registrationWithCellClass:UICollectionViewListCell.class
        configurationHandler:^(UICollectionViewListCell *cell, __unused NSIndexPath *path, NSString *title) {
            [weakSelf configureCell:cell title:title];
        }];
    _dividerRegistration = [UICollectionViewSupplementaryRegistration
        registrationWithSupplementaryClass:ApolloDuoAccountSidebarDivider.class
                               elementKind:UICollectionElementKindSectionHeader
                      configurationHandler:^(__unused UICollectionReusableView *view, __unused NSString *kind,
                                             __unused NSIndexPath *path) {}];

    [NSLayoutConstraint activateConstraints:@[
        [_identity.topAnchor constraintEqualToAnchor:_panelContent.topAnchor constant:8],
        [_identity.leadingAnchor constraintEqualToAnchor:_panelContent.leadingAnchor constant:8],
        [_identity.trailingAnchor constraintEqualToAnchor:_panelContent.trailingAnchor constant:-8],
        [_identityFill.topAnchor constraintEqualToAnchor:_identity.topAnchor],
        [_identityFill.bottomAnchor constraintEqualToAnchor:_identity.bottomAnchor],
        [_identityFill.leadingAnchor constraintEqualToAnchor:_identity.leadingAnchor],
        [_identityFill.trailingAnchor constraintEqualToAnchor:_identity.trailingAnchor],
        [_avatarSlot.leadingAnchor constraintEqualToAnchor:_identity.leadingAnchor constant:12],
        [_avatarSlot.centerYAnchor constraintEqualToAnchor:_identity.centerYAnchor],
        [_avatarSlot.widthAnchor constraintEqualToConstant:40],
        [_avatarSlot.heightAnchor constraintEqualToConstant:40],
        [_nameLabel.leadingAnchor constraintEqualToAnchor:_avatarSlot.trailingAnchor constant:12],
        [_nameLabel.topAnchor constraintEqualToAnchor:_identity.topAnchor constant:12],
        [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_identityChevron.leadingAnchor constant:-8],
        [_viewProfileLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_viewProfileLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:2],
        [_viewProfileLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_identityChevron.leadingAnchor constant:-8],
        [_viewProfileLabel.bottomAnchor constraintEqualToAnchor:_identity.bottomAnchor constant:-12],
        [_identityChevron.trailingAnchor constraintEqualToAnchor:_identity.trailingAnchor constant:-14],
        [_identityChevron.centerYAnchor constraintEqualToAnchor:_identity.centerYAnchor],
        [_identity.heightAnchor constraintGreaterThanOrEqualToConstant:64],
        [_collection.topAnchor constraintEqualToAnchor:_identity.bottomAnchor constant:6],
        [_collection.leadingAnchor constraintEqualToAnchor:_panelContent.leadingAnchor],
        [_collection.trailingAnchor constraintEqualToAnchor:_panelContent.trailingAnchor],
        [_collection.bottomAnchor constraintEqualToAnchor:_panelContent.bottomAnchor],
    ]];

    // One avatar travels from the tab into the panel's identity card.
    _avatarView = [UIImageView new];
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.userInteractionEnabled = NO;
    _avatarView.backgroundColor = UIColor.tertiarySystemFillColor;
    _avatarView.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
    _avatarView.layer.borderWidth = 0.5;
    [_glass.contentView addSubview:_avatarView];

    UIImageSymbolConfiguration *tabChevron = [UIImageSymbolConfiguration configurationWithPointSize:11
                                                                                             weight:UIImageSymbolWeightBold];
    _chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward" withConfiguration:tabChevron]];
    _chevron.tintColor = UIColor.secondaryLabelColor;
    _chevron.contentMode = UIViewContentModeCenter;
    _chevron.userInteractionEnabled = NO;
    [_glass.contentView addSubview:_chevron];

    // Press-and-release (with the press feedback) or a drag inward opens the
    // tab. As a panel, a drag toward the edge closes it; rows scroll freely.
    _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(pressed:)];
    _press.minimumPressDuration = 0;
    _press.allowableMovement = CGFLOAT_MAX;
    _press.cancelsTouchesInView = NO;
    _press.delegate = self;
    [_glass addGestureRecognizer:_press];
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    _pan.maximumNumberOfTouches = 1;
    _pan.delegate = self;
    [_glass addGestureRecognizer:_pan];
    [_collection.panGestureRecognizer requireGestureRecognizerToFail:_pan];

    [self updateIdentity];
    [self updateAccent];
}

- (UICollectionViewLayout *)makeLayout {
    return [[UICollectionViewCompositionalLayout alloc] initWithSectionProvider:
        ^NSCollectionLayoutSection *(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
            UICollectionLayoutListConfiguration *list =
                [[UICollectionLayoutListConfiguration alloc] initWithAppearance:UICollectionLayoutListAppearanceSidebar];
            list.backgroundColor = UIColor.clearColor;
            list.showsSeparators = NO;
            // A hairline header divides each group from the one above.
            list.headerMode = section > 0 ? UICollectionLayoutListHeaderModeSupplementary : UICollectionLayoutListHeaderModeNone;
            NSCollectionLayoutSection *layout = [NSCollectionLayoutSection sectionWithListConfiguration:list
                                                                                     layoutEnvironment:environment];
            layout.contentInsets = NSDirectionalEdgeInsetsMake(2, 8, 2, 8);
            return layout;
        }];
}

- (void)applyMaterial {
    UIVisualEffect *effect = nil;
    UIColor *background = UIColor.clearColor;
    if (UIAccessibilityIsReduceTransparencyEnabled()) {
        background = UIColor.secondarySystemBackgroundColor;
    } else if (@available(iOS 26.0, *)) {
        effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    } else {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
    }
    _glass.effect = effect;
    _glass.backgroundColor = background;
    _appliedRadius = -1;
}

- (void)transparencyChanged:(__unused NSNotification *)notification {
    [self applyMaterial];
    [self applyRadius:ApolloDuoLerp(_geometry.tabRadius, _geometry.panelRadius, _progress)];
}

- (void)themeChanged:(__unused NSNotification *)notification {
    // Read the palette after Apollo's own theme observers have run.
    __weak ApolloDuoAccountSidebar *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateAccent];
        [weakSelf reloadRows];
    });
}

- (UIColor *)accent {
    return ApolloThemeAccentColor() ?: self.container.tintColor ?: UIColor.systemBlueColor;
}

- (void)updateAccent {
    _viewProfileLabel.textColor = [self accent];
}

- (void)updateIdentity {
    // A stable placeholder until the profile's avatar loads.
    UIImage *avatar = self.avatar ?: [UIImage systemImageNamed:@"person.crop.circle.fill"];
    if (_avatarView.image != avatar) _avatarView.image = avatar;
    _avatarView.tintColor = UIColor.tertiaryLabelColor;
    _avatarView.contentMode = self.avatar ? UIViewContentModeScaleAspectFill : UIViewContentModeScaleAspectFit;
    _nameLabel.text = self.name.length ? self.name : @"Profile";
    _identity.accessibilityLabel = _nameLabel.text;
    _identity.accessibilityHint = @"Returns to the profile.";
    _identity.accessibilityValue = @"View Profile";
    _glass.accessibilityValue = self.currentTitle;
}

- (void)setAvatar:(UIImage *)avatar {
    if (_avatar == avatar) return;
    _avatar = avatar;
    [self updateIdentity];
}

- (void)setName:(NSString *)name {
    if ([_name isEqualToString:name] || (!_name && !name)) return;
    _name = [name copy];
    [self updateIdentity];
    _hasGeometry = NO;
    [self layout];
}

- (void)setCurrentTitle:(NSString *)currentTitle {
    if ([_currentTitle isEqualToString:currentTitle] || (!_currentTitle && !currentTitle)) return;
    _currentTitle = [currentTitle copy];
    [self updateIdentity];
    [self reloadRows];
}

- (void)setGroups:(NSArray<NSArray<NSString *> *> *)groups {
    if ([_groups isEqualToArray:groups]) return;
    _groups = [groups copy] ?: @[];
    [self reloadRows];
}

- (void)reloadRows {
    [_collection reloadData];
}

#pragma mark - Rows

- (UIImage *)imageForTitle:(NSString *)title {
    NSString *symbol = ApolloDuoAccountSidebarSymbol(title);
    UIImage *image = symbol ? [UIImage systemImageNamed:symbol] : nil;
    if (!image) image = [self.nativeImages[title] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    return image;
}

- (void)configureCell:(UICollectionViewListCell *)cell title:(NSString *)title {
    BOOL current = [title isEqualToString:self.currentTitle];
    UIColor *accent = [self accent];
    UIListContentConfiguration *content = [UIListContentConfiguration sidebarCellConfiguration];
    content.text = title;
    content.image = [self imageForTitle:title];
    content.imageProperties.tintColor = [title isEqualToString:@"Moderator Zone"] ? UIColor.systemGreenColor : accent;
    content.imageProperties.reservedLayoutSize = CGSizeMake(UIListContentImageStandardDimension, 0);
    content.imageProperties.maximumSize = CGSizeMake(26, 26);
    UIFont *body = [UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:cell.traitCollection];
    if (current) {
        UIFontDescriptor *descriptor = [body.fontDescriptor fontDescriptorByAddingAttributes:@{
            UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(UIFontWeightSemibold)}}];
        body = [UIFont fontWithDescriptor:descriptor size:0];
    }
    content.textProperties.font = body;
    content.textProperties.adjustsFontForContentSizeCategory = YES;
    content.textProperties.color = current ? accent : UIColor.labelColor;
    cell.contentConfiguration = content;

    UIColor *base = current ? [accent colorWithAlphaComponent:0.16] : UIColor.clearColor;
    UIColor *pressed = current ? [accent colorWithAlphaComponent:0.24] : UIColor.tertiarySystemFillColor;
    UIBackgroundConfiguration *background = [UIBackgroundConfiguration listSidebarCellConfiguration];
    background.backgroundColor = base;
    background.cornerRadius = 12;
    cell.backgroundConfiguration = background;
    if (@available(iOS 15.0, *)) {
        // Keep the current row's tint; a press only darkens the row.
        cell.configurationUpdateHandler = ^(UICollectionViewCell *updated, UICellConfigurationState *state) {
            UIBackgroundConfiguration *next = [UIBackgroundConfiguration listSidebarCellConfiguration];
            next.backgroundColor = state.highlighted ? pressed : base;
            next.cornerRadius = 12;
            updated.backgroundConfiguration = next;
        };
    }
    if (current) {
        UICellAccessoryCheckmark *check = [UICellAccessoryCheckmark new];
        check.tintColor = accent;
        cell.accessories = @[check];
    } else {
        cell.accessories = @[];
    }
    cell.tintColor = accent;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (current ? UIAccessibilityTraitSelected : 0);
}

- (NSInteger)numberOfSectionsInCollectionView:(__unused UICollectionView *)collectionView {
    return self.groups.count;
}

- (NSInteger)collectionView:(__unused UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return section < (NSInteger)self.groups.count ? self.groups[section].count : 0;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)path {
    NSString *title = self.groups[path.section][path.item];
    return [collectionView dequeueConfiguredReusableCellWithRegistration:_cellRegistration forIndexPath:path item:title];
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(__unused NSString *)kind atIndexPath:(NSIndexPath *)path {
    return [collectionView dequeueConfiguredReusableSupplementaryViewWithRegistration:_dividerRegistration forIndexPath:path];
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)path {
    [collectionView deselectItemAtIndexPath:path animated:YES];
    if (path.section >= (NSInteger)self.groups.count || path.item >= (NSInteger)self.groups[path.section].count) return;
    NSString *title = self.groups[path.section][path.item];
    ApolloLog(@"[DuoAccount] sidebar picked %@", title);
    [self closeAnimated:YES];
    if (self.didSelect) self.didSelect(title);
}

- (void)identityTapped {
    [self viewProfile];
}

- (void)identityHighlight {
    _identityFill.backgroundColor = UIColor.quaternaryLabelColor;
}

- (void)identityUnhighlight {
    _identityFill.backgroundColor = UIColor.tertiarySystemFillColor;
}

- (void)viewProfile {
    ApolloLog(@"[DuoAccount] sidebar View Profile");
    [self closeAnimated:YES];
    if (self.didSelect) self.didSelect(nil);
}

#pragma mark - Geometry

- (CGFloat)reserve {
    return _hasGeometry ? _geometry.reserve : 52;
}

- (BOOL)panelVisible {
    return _progress > 0.001 || _animator != nil || _dragging;
}

- (CGFloat)travel {
    CGFloat travel = _rtl ? CGRectGetMinX(_geometry.tabVisible) - CGRectGetMinX(_geometry.panel)
                          : CGRectGetMaxX(_geometry.panel) - CGRectGetMaxX(_geometry.tabVisible);
    return MAX(1, travel);
}

- (void)layout {
    UIView *container = self.container;
    if (!container || CGRectIsEmpty(container.bounds)) return;
    BOOL rtl = container.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    UIEdgeInsets safe = container.safeAreaInsets;
    CGFloat scale = [[UIFontMetrics defaultMetrics] scaledValueForValue:17 compatibleWithTraitCollection:container.traitCollection] / 17.0;
    if (_hasGeometry && rtl == _rtl && CGRectEqualToRect(_layoutBounds, container.bounds)
        && UIEdgeInsetsEqualToEdgeInsets(_layoutInsets, safe) && fabs(scale - _layoutScale) < 0.01) return;
    CGFloat displayRadius = 0;
    UIScreen *screen = container.window.windowScene.screen;
    if ([screen respondsToSelector:@selector(_displayCornerRadius)])
        displayRadius = ((CGFloat (*)(id, SEL))objc_msgSend)(screen, @selector(_displayCornerRadius));
    _geometry = ApolloDuoAccountSidebarGeometryFor(container.bounds, safe.top, safe.left, safe.bottom, safe.right, rtl,
                                                   displayRadius, scale);
    _hasGeometry = YES;
    _rtl = rtl;
    _layoutBounds = container.bounds;
    _layoutInsets = safe;
    _layoutScale = scale;
    _scrim.frame = container.bounds;
    _glass.semanticContentAttribute = container.semanticContentAttribute;
    [UIView performWithoutAnimation:^{
        CGAffineTransform transform = self->_panelContent.transform;
        self->_panelContent.transform = CGAffineTransformIdentity;
        self->_panelContent.frame = CGRectMake(0, 0, CGRectGetWidth(self->_geometry.panel), CGRectGetHeight(self->_geometry.panel));
        [self->_panelContent layoutIfNeeded];
        CGRect slot = [self->_avatarSlot.superview convertRect:self->_avatarSlot.frame toView:self->_panelContent];
        self->_openAvatarFrame = CGRectOffset(slot, CGRectGetMinX(self->_geometry.panel), CGRectGetMinY(self->_geometry.panel));
        self->_identityFill.layer.cornerRadius = MAX(12, self->_geometry.panelRadius - 8);
        self->_panelContent.transform = transform;
        if (!self->_animator && !self->_dragging) [self applyProgress:self->_progress];
    }];
}

- (void)applyRadius:(CGFloat)radius {
    if (fabs(radius - _appliedRadius) < 0.01) return;
    _appliedRadius = radius;
    if (@available(iOS 26.0, *)) {
        _glass.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:radius]];
    } else {
        _glass.layer.cornerRadius = radius;
        _glass.layer.cornerCurve = kCACornerCurveContinuous;
    }
}

// Lays the tab, the panel and everything between them out for `progress`.
- (void)applyProgress:(CGFloat)progress {
    if (!_hasGeometry) return;
    progress = ApolloDuoClamp01(progress);
    _progress = progress;
    ApolloDuoAccountSidebarGeometry geometry = _geometry;
    if (!CGAffineTransformIsIdentity(_glass.transform) && !_pressed) _glass.transform = CGAffineTransformIdentity;
    CGRect frame = ApolloDuoLerpRect(geometry.tab, geometry.panel, progress);
    // Bounds and center, not frame: the press feedback scales the tab.
    _glass.bounds = CGRectMake(0, 0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    _glass.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    [self applyRadius:ApolloDuoLerp(geometry.tabRadius, geometry.panelRadius, progress)];

    // The panel's contents stay where the open panel shows them, growing
    // slightly into place as the glass reaches them.
    CGSize panelSize = geometry.panel.size;
    _panelContent.bounds = CGRectMake(0, 0, panelSize.width, panelSize.height);
    _panelContent.center = CGPointMake(CGRectGetMidX(geometry.panel) - CGRectGetMinX(frame),
                                       CGRectGetMidY(geometry.panel) - CGRectGetMinY(frame));
    CGFloat contentScale = ApolloDuoLerp(0.94, 1, progress);
    _panelContent.transform = CGAffineTransformMakeScale(contentScale, contentScale);
    _panelContent.alpha = ApolloDuoClamp01((progress - 0.3) / 0.7);

    // The avatar moves from the tab into the identity card.
    CGRect visible = geometry.tabVisible;
    CGRect tabAvatar = CGRectMake(CGRectGetMidX(visible) - 15, CGRectGetMinY(visible) + 10, 30, 30);
    CGRect avatar = ApolloDuoLerpRect(tabAvatar, _openAvatarFrame, progress);
    _avatarView.frame = CGRectOffset(avatar, -CGRectGetMinX(frame), -CGRectGetMinY(frame));
    _avatarView.layer.cornerRadius = CGRectGetWidth(avatar) / 2;
    [_chevron sizeToFit];
    _chevron.center = CGPointMake(CGRectGetMidX(visible) - CGRectGetMinX(frame),
                                  CGRectGetMaxY(visible) - 14 - CGRectGetMinY(frame));
    _chevron.alpha = ApolloDuoClamp01(1 - progress * 3);

    _scrim.alpha = progress;
    _scrim.userInteractionEnabled = progress > 0.001;
    BOOL tab = progress < 0.001;
    _glass.tabMode = tab;
    _glass.touchRect = CGRectInset(CGRectOffset(visible, -CGRectGetMinX(frame), -CGRectGetMinY(frame)), 0, -4);
    _glass.isAccessibilityElement = tab;
    _glass.accessibilityViewIsModal = !tab;
    _glass.userInteractionEnabled = tab ? _tabShown : YES;
    _panelContent.accessibilityElementsHidden = tab;
}

#pragma mark - Showing

- (void)setTabShown:(BOOL)shown animated:(BOOL)animated {
    if (shown == _tabShown) return;
    _tabShown = shown;
    if (!shown && self.panelVisible) [self closeAnimated:NO];
    [self layout];
    void (^change)(void) = ^{
        self->_glass.alpha = shown ? 1 : 0;
    };
    self->_glass.userInteractionEnabled = shown;
    if (animated && self.container.window && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:change completion:nil];
    } else {
        change();
    }
}

- (void)bringToFront {
    UIView *container = self.container;
    if (_scrim.superview != container || _glass.superview != container) return;
    if (container.subviews.lastObject == _glass && container.subviews.count > 1
        && container.subviews[container.subviews.count - 2] == _scrim) return;
    [container bringSubviewToFront:_scrim];
    [container bringSubviewToFront:_glass];
}

- (void)prepareToOpen {
    if (self.willOpen) self.willOpen();
    [self updateIdentity];
    [self updateAccent];
    [self bringToFront];
    _hasGeometry = NO;
    [self layout];
}

// Where an animation in flight has got to, made the views' real state.
- (void)interrupt {
    if (!_animator) return;
    CALayer *presented = _glass.layer.presentationLayer;
    CGFloat progress = _progress;
    CGFloat span = CGRectGetWidth(_geometry.panel) - CGRectGetWidth(_geometry.tab);
    if (presented && span > 1) progress = ApolloDuoClamp01((CGRectGetWidth(presented.frame) - CGRectGetWidth(_geometry.tab)) / span);
    UIViewPropertyAnimator *animator = _animator;
    _animator = nil;
    [animator stopAnimation:YES];
    ApolloFullFrameRateEnd(0);
    [UIView performWithoutAnimation:^{ [self applyProgress:progress]; }];
}

- (void)animateToProgress:(CGFloat)target velocity:(CGFloat)inwardVelocity {
    [self interrupt];
    UIView *container = self.container;
    BOOL opening = target > 0.5;
    if (!container.window) {
        [self applyProgress:target];
        [self settledOpen:opening];
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        // Reduce Motion: the panel fades in and out where it stands.
        [UIView performWithoutAnimation:^{
            if (opening) {
                self->_glass.alpha = 0;
                [self applyProgress:1];
            }
        }];
        [UIView animateWithDuration:0.2 animations:^{
            self->_glass.alpha = opening ? 1 : 0;
            self->_scrim.alpha = opening ? 1 : 0;
        } completion:^(__unused BOOL finished) {
            if (opening) {
                [self settledOpen:YES];
                return;
            }
            [self applyProgress:0];
            [UIView animateWithDuration:0.2 animations:^{ self->_glass.alpha = self->_tabShown ? 1 : 0; }];
            [self settledOpen:NO];
        }];
        return;
    }
    CGFloat remaining = fabs(target - _progress) * [self travel];
    CGFloat toward = opening ? inwardVelocity : -inwardVelocity;
    CGFloat relative = remaining > 1 ? MAX(0, toward) / remaining : 0;
    // Opening settles with a little give, closing without any.
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithDampingRatio:opening ? 0.84 : 1.0
                                                                            initialVelocity:CGVectorMake(relative, relative)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:opening ? 0.5 : 0.42
                                                                      timingParameters:spring];
    animator.interruptible = YES;
    [animator addAnimations:^{ [self applyProgress:target]; }];
    __weak ApolloDuoAccountSidebar *weakSelf = self;
    __weak UIViewPropertyAnimator *weakAnimator = animator;
    [animator addCompletion:^(__unused UIViewAnimatingPosition position) {
        ApolloDuoAccountSidebar *sidebar = weakSelf;
        if (!sidebar || sidebar->_animator != weakAnimator) return;
        sidebar->_animator = nil;
        ApolloFullFrameRateEnd(0.1);
        [sidebar settledOpen:opening];
    }];
    _animator = animator;
    ApolloFullFrameRateBegin();
    [animator startAnimation];
}

- (void)settledOpen:(BOOL)open {
    if (open) {
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _identity);
    } else {
        _scrim.userInteractionEnabled = NO;
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _tabShown ? _glass : nil);
    }
}

- (void)openAnimated:(BOOL)animated {
    if (!_tabShown) return;
    [self prepareToOpen];
    ApolloLog(@"[DuoAccount] sidebar opening animated=%d", animated);
    if (animated) [self animateToProgress:1 velocity:0];
    else {
        [self interrupt];
        [self applyProgress:1];
        [self settledOpen:YES];
    }
}

- (void)closeAnimated:(BOOL)animated {
    if (!self.panelVisible) return;
    if (animated) {
        [self animateToProgress:0 velocity:0];
        return;
    }
    [self interrupt];
    _dragging = NO;
    [UIView performWithoutAnimation:^{
        [self applyProgress:0];
        self->_glass.alpha = self->_tabShown ? 1 : 0;
    }];
    [self settledOpen:NO];
}

- (void)escape {
    [self closeAnimated:YES];
}

- (void)activateTab {
    [self openAnimated:YES];
}

- (void)scrimTapped {
    [self closeAnimated:YES];
}

- (void)remove {
    [self interrupt];
    [_scrim removeFromSuperview];
    [_glass removeFromSuperview];
    _tabShown = NO;
    _progress = 0;
}

#pragma mark - Gestures

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return (gesture == _press && other == _pan) || (gesture == _pan && other == _press);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture == _press) return _tabShown && _progress < 0.001 && !_animator;
    if (gesture != _pan) return YES;
    UIView *container = self.container;
    CGPoint translation = [_pan translationInView:container];
    CGPoint velocity = [_pan velocityInView:container];
    CGFloat inward = _rtl ? -translation.x : translation.x;
    CGFloat inwardVelocity = _rtl ? -velocity.x : velocity.x;
    // Mostly closed: a drag inward; mostly open: toward the edge.
    BOOL towardOpen = _progress < 0.5;
    if (towardOpen && !_tabShown) return NO;
    return towardOpen ? ApolloDuoDragIsRightward(inward, translation.y, inwardVelocity, velocity.y)
                      : ApolloDuoDragIsLeftward(inward, translation.y, inwardVelocity, velocity.y);
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    UIView *glass = _glass;
    [UIView animateWithDuration:pressed ? 0.14 : 0.32 delay:0 usingSpringWithDamping:pressed ? 1.0 : 0.6
          initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        glass.transform = pressed ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
    } completion:nil];
}

- (void)pressed:(UILongPressGestureRecognizer *)press {
    switch (press.state) {
        case UIGestureRecognizerStateBegan:
            [self setPressed:YES];
            break;
        case UIGestureRecognizerStateEnded: {
            [self setPressed:NO];
            CGPoint point = [press locationInView:_glass];
            if (!_dragging && CGRectContainsPoint(CGRectInset(_glass.touchRect, -8, -8), point)) [self openAnimated:YES];
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            [self setPressed:NO];
            break;
        default:
            break;
    }
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    ApolloFullFrameRateFollowGesture(pan, 0.5);
    UIView *container = self.container;
    CGFloat inward = [pan translationInView:container].x * (_rtl ? -1 : 1);
    CGFloat inwardVelocity = [pan velocityInView:container].x * (_rtl ? -1 : 1);
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            [self interrupt];
            if (_progress < 0.001) [self prepareToOpen];
            [self setPressed:NO];
            _glass.transform = CGAffineTransformIdentity;
            _dragging = YES;
            _dragStart = _progress;
            ApolloLog(@"[DuoAccount] sidebar drag began at %.2f", _dragStart);
            break;
        case UIGestureRecognizerStateChanged: {
            if (!container.window) {
                pan.enabled = NO;
                pan.enabled = YES;
                break;
            }
            CGFloat progress = ApolloDuoPanelDragProgress(_dragStart, inward, [self travel]);
            [UIView performWithoutAnimation:^{ [self applyProgress:progress]; }];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            if (!_dragging) break;
            _dragging = NO;
            BOOL cancelled = pan.state != UIGestureRecognizerStateEnded;
            BOOL open = ApolloDuoPanelDragEndsOpen(_dragStart > 0.5, _progress, cancelled ? 0 : inwardVelocity,
                                                   [self travel], cancelled);
            ApolloLog(@"[DuoAccount] sidebar drag ended at %.2f open=%d cancelled=%d", _progress, open, cancelled);
            [self animateToProgress:open ? 1 : 0 velocity:cancelled ? 0 : inwardVelocity];
            break;
        }
        default:
            break;
    }
}

@end
