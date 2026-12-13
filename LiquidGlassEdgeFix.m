#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

// ============================================================================
// LiquidGlassEdgeFix v4
// 1. Instant 60fps player registry (zero previous-video lag on swipe) +
//    realClip + mirrorClip inside a single radius-52 matte blur container
//    with 10pt overlap so video descriptions stay 100% sharp.
// 2. Smooth dark matte veil matching Instagram Reels bottom finish.
// 3. Frame-0 progress bar hiding via CALayer mask; pure white styling when
//    scrubbing, invisible when idle.
// ============================================================================

// Diagnostic flags
static BOOL gFoundTabBar = NO;
static BOOL gFoundPlayer = NO;
static BOOL gFoundProgress = NO;
static BOOL gUsedPortal = NO;
static BOOL gUsedBlurFilter = NO;

// Cached runtime classes
static Class gClsTTKTabBar = Nil;
static Class gClsTTKFeedPlayerContainer = Nil;
static Class gClsAWEVideoPlayerView = Nil;
static Class gClsProgressBar = Nil;
static Class gClsDemaciaSlider = Nil;
static Class gClsTTKTabBarBlurView = Nil;
static Class gClsUIPortalView = Nil;
static Class gClsCAPortalLayer = Nil;
static Class gClsCAFilter = Nil;

// Shared state
static CGFloat gSettledEdge = 0.0;
static NSHashTable<UIView *> *gAllPlayers = nil;

// Scrubbing state
static BOOL gIsScrubbing = NO;
static NSTimer *gHideScrubberTimer = nil;
static NSHashTable<UIView *> *gTrackedProgressBars = nil;
static NSHashTable<UITouch *> *gCandidateScrubTouches = nil;
static NSHashTable<UITouch *> *gActiveScrubTouches = nil;

static const void *kOrigMaskKey = &kOrigMaskKey;
static const void *kEmptyMaskKey = &kEmptyMaskKey;
static const void *kOrigBgColorKey = &kOrigBgColorKey;
static const void *kTouchStartPtKey = &kTouchStartPtKey;

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);
static void LGFStyleProgressBarWhite(UIView *bar);

static UIWindow *LGFKeyWindow(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow) return w;
        }
        if (ws.windows.firstObject) return ws.windows.firstObject;
    }
    return nil;
}

static void LGFInitCachedClasses(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gClsTTKTabBar = NSClassFromString(@"TTKTabBar");
        gClsTTKFeedPlayerContainer = NSClassFromString(@"TTKFeedPlayerContainerView");
        gClsAWEVideoPlayerView = NSClassFromString(@"AWEVideoPlayerView");
        gClsProgressBar = NSClassFromString(@"AWEFeedPlayerBottomProgressBar");
        gClsDemaciaSlider = NSClassFromString(@"AWEDemaciaPlayerProgressSlider");
        gClsTTKTabBarBlurView = NSClassFromString(@"TTKTabBarBlurView");
        gClsUIPortalView = NSClassFromString(@"_UIPortalView");
        gClsCAPortalLayer = NSClassFromString(@"CAPortalLayer");
        gClsCAFilter = NSClassFromString(@"CAFilter");

        gAllPlayers = [NSHashTable weakObjectsHashTable];
        gTrackedProgressBars = [NSHashTable weakObjectsHashTable];
        gCandidateScrubTouches = [NSHashTable weakObjectsHashTable];
        gActiveScrubTouches = [NSHashTable weakObjectsHashTable];
    });
}

// ============================================================================
// Progress Bar Tracking, Masking, White Styling & Scrub Detection
// ============================================================================

static BOOL LGFIsFeedProgressBar(UIView *view, UIWindow *winHint) {
    if (!view) return NO;
    if (gClsProgressBar && [view isKindOfClass:gClsProgressBar]) {
        return YES;
    }
    if (gClsDemaciaSlider && [view isKindOfClass:gClsDemaciaSlider]) {
        UIWindow *win = winHint ?: view.window;
        if (!win) return NO;
        CGRect r = [view convertRect:view.bounds toView:win];
        CGFloat winH = win.bounds.size.height;
        if (winH < 200.0) return NO;
        return (CGRectGetMaxY(r) > winH - 170.0 && r.size.height <= 64.0 && r.size.width > 80.0);
    }
    return NO;
}

static UIImage *LGFWhiteTrackImage(BOOL soft) {
    static UIImage *solidImg = nil;
    static UIImage *softImg = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        UIGraphicsImageRenderer *r1 = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4.0, 4.0) format:fmt];
        UIImage *raw1 = [r1 imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor whiteColor] setFill];
            [ctx fillRect:CGRectMake(0.0, 0.0, 4.0, 4.0)];
        }];
        solidImg = [raw1 resizableImageWithCapInsets:UIEdgeInsetsMake(1.0, 1.0, 1.0, 1.0)];

        UIGraphicsImageRenderer *r2 = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4.0, 4.0) format:fmt];
        UIImage *raw2 = [r2 imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithWhite:1.0 alpha:0.28] setFill];
            [ctx fillRect:CGRectMake(0.0, 0.0, 4.0, 4.0)];
        }];
        softImg = [raw2 resizableImageWithCapInsets:UIEdgeInsetsMake(1.0, 1.0, 1.0, 1.0)];
    });
    return soft ? softImg : solidImg;
}

static void LGFStyleProgressBarWhite(UIView *bar) {
    if (!bar) return;

    UIColor *pureWhite = [UIColor whiteColor];
    UIColor *softWhite = [UIColor colorWithWhite:1.0 alpha:0.28];
    UIImage *whiteImg = LGFWhiteTrackImage(NO);
    UIImage *softWhiteImg = LGFWhiteTrackImage(YES);
    CGFloat barW = bar.bounds.size.width;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:bar];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 60) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if ([v isKindOfClass:[UISlider class]]) {
            UISlider *slider = (UISlider *)v;
            slider.minimumTrackTintColor = pureWhite;
            slider.maximumTrackTintColor = softWhite;
            slider.thumbTintColor = pureWhite;
            [slider setMinimumTrackImage:whiteImg forState:UIControlStateNormal];
            [slider setMinimumTrackImage:whiteImg forState:UIControlStateHighlighted];
            [slider setMaximumTrackImage:softWhiteImg forState:UIControlStateNormal];
            [slider setMaximumTrackImage:softWhiteImg forState:UIControlStateHighlighted];
        }

        NSArray<NSString *> *whiteColorSelectors = @[
            @"setMinimumTrackTintColor:",
            @"setThumbTintColor:",
            @"setProgressColor:",
            @"setProgressBarProgressColor:",
            @"setToBePlayedColor:"
        ];
        for (NSString *selName in whiteColorSelectors) {
            SEL s = NSSelectorFromString(selName);
            if ([v respondsToSelector:s]) {
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, s, pureWhite);
            }
        }

        NSArray<NSString *> *softColorSelectors = @[
            @"setMaximumTrackTintColor:",
            @"setNotPlayedColor:",
            @"setMaximumTrackImageColor:"
        ];
        for (NSString *selName in softColorSelectors) {
            SEL s = NSSelectorFromString(selName);
            if ([v respondsToSelector:s]) {
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, s, softWhite);
            }
        }

        NSArray<NSString *> *whiteImgSelectors = @[
            @"setBoldMinimumTrackImage:",
            @"setStrongMinimumTrackImage:",
            @"setStableMinimumTrackImage:"
        ];
        for (NSString *selName in whiteImgSelectors) {
            SEL s = NSSelectorFromString(selName);
            if ([v respondsToSelector:s]) {
                ((void (*)(id, SEL, UIImage *))objc_msgSend)(v, s, whiteImg);
            }
        }

        NSArray<NSString *> *softImgSelectors = @[
            @"setBoldMaximumTrackImage:",
            @"setStrongMaximumTrackImage:",
            @"setStableMaximumTrackImage:"
        ];
        for (NSString *selName in softImgSelectors) {
            SEL s = NSSelectorFromString(selName);
            if ([v respondsToSelector:s]) {
                ((void (*)(id, SEL, UIImage *))objc_msgSend)(v, s, softWhiteImg);
            }
        }

        if ([v isKindOfClass:[UILabel class]]) {
            ((UILabel *)v).textColor = pureWhite;
        } else if (![v isKindOfClass:[UISlider class]] &&
                   ![v isKindOfClass:[UIImageView class]] &&
                   v != bar &&
                   v.bounds.size.height > 0.0 &&
                   v.bounds.size.height <= 14.0) {
            if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > 0.05) {
                if (barW > 0.0 && v.bounds.size.width >= barW * 0.88) {
                    v.backgroundColor = softWhite;
                } else {
                    v.backgroundColor = pureWhite;
                }
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
}

static void LGFTrackProgressBar(UIView *bar) {
    if (!bar) return;
    gFoundProgress = YES;
    [gTrackedProgressBars addObject:bar];
    LGFApplyMaskToProgressBar(bar, !gIsScrubbing, NO);
}

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated) {
    if (!bar) return;

    bar.hidden = NO;
    bar.userInteractionEnabled = YES;

    CALayer *emptyMask = objc_getAssociatedObject(bar, kEmptyMaskKey);
    if (!emptyMask) {
        emptyMask = [CALayer layer];
        emptyMask.frame = CGRectZero;
        emptyMask.backgroundColor = [UIColor blackColor].CGColor;
        objc_setAssociatedObject(bar, kEmptyMaskKey, emptyMask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (hide) {
        if (bar.layer.mask != emptyMask) {
            if (!objc_getAssociatedObject(bar, kOrigMaskKey)) {
                id saved = bar.layer.mask ?: [NSNull null];
                objc_setAssociatedObject(bar, kOrigMaskKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (animated) {
                CATransition *tr = [CATransition animation];
                tr.type = kCATransitionFade;
                tr.duration = 0.20;
                [bar.layer addAnimation:tr forKey:@"LGFMaskFade"];
            }
            bar.layer.mask = emptyMask;
        }
    } else {
        LGFStyleProgressBarWhite(bar);
        if (bar.layer.mask == emptyMask) {
            id saved = objc_getAssociatedObject(bar, kOrigMaskKey);
            CALayer *origMask = ([saved isKindOfClass:[CALayer class]]) ? (CALayer *)saved : nil;
            if (animated) {
                CATransition *tr = [CATransition animation];
                tr.type = kCATransitionFade;
                tr.duration = 0.15;
                [bar.layer addAnimation:tr forKey:@"LGFMaskFade"];
            }
            bar.layer.mask = origMask;
        }
    }
}

static void LGFSetScrubbing(BOOL scrubbing) {
    [gHideScrubberTimer invalidate];
    gHideScrubberTimer = nil;

    if (gIsScrubbing == scrubbing) return;
    gIsScrubbing = scrubbing;

    NSArray<UIView *> *bars = gTrackedProgressBars.allObjects;
    for (UIView *bar in bars) {
        if (!bar.window) continue;
        LGFApplyMaskToProgressBar(bar, !gIsScrubbing, YES);
    }
}

static void LGFScheduleHideScrubber(void) {
    [gHideScrubberTimer invalidate];
    gHideScrubberTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 repeats:NO block:^(NSTimer * _Nonnull timer) {
        gHideScrubberTimer = nil;
        if (gActiveScrubTouches.count > 0) return;
        LGFSetScrubbing(NO);
    }];
}

// ============================================================================
// Matte Instagram-Style Edge Blur Manager (60fps Instant Player Registry)
// ============================================================================

@interface LGFEdgeBlurManager : NSObject

@property (nonatomic, strong) UIView *outerHost;
@property (nonatomic, strong) CAGradientLayer *outerMask;
@property (nonatomic, strong) UIView *blurContainer;
@property (nonatomic, strong) UIView *realClip;
@property (nonatomic, strong) UIView *mirrorClip;
@property (nonatomic, strong) UIView *portalTop;
@property (nonatomic, strong) UIView *portalBottom;
@property (nonatomic, strong) CALayer *portalTopLayer;
@property (nonatomic, strong) CALayer *portalBottomLayer;
@property (nonatomic, strong) UIVisualEffectView *fallbackBlurView;
@property (nonatomic, strong) UIView *matteVeilView;
@property (nonatomic, strong) CAGradientLayer *matteVeilLayer;
@property (nonatomic, strong) CADisplayLink *displayLink;

@property (nonatomic, weak) UIView *cachedTabBar;
@property (nonatomic, weak) UIScrollView *cachedFeedScrollView;
@property (nonatomic, weak) UIView *currentPortalSource;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;
@property (nonatomic, assign) NSInteger consecutivePlayerMisses;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;
- (void)scanProgressBarsInScrollView:(UIWindow *)win;

@end

@implementation LGFEdgeBlurManager

+ (instancetype)shared {
    static LGFEdgeBlurManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [LGFEdgeBlurManager new];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        LGFInitCachedClasses();
        _hiddenBgViews = [NSHashTable weakObjectsHashTable];
        _clearedBgColorViews = [NSHashTable weakObjectsHashTable];
        _lastTreeSearchTime = 0;
        _consecutivePlayerMisses = 0;

        // Outer host carries the top feather mask (only 10pt above edge -> descriptions never blurred)
        _outerHost = [[UIView alloc] initWithFrame:CGRectZero];
        _outerHost.clipsToBounds = YES;
        _outerHost.userInteractionEnabled = NO;
        _outerHost.backgroundColor = [UIColor clearColor];
        _outerHost.hidden = YES;

        _outerMask = [CAGradientLayer layer];
        _outerMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.22].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.72].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor
        ];
        _outerMask.startPoint = CGPointMake(0.5, 0.0);
        _outerMask.endPoint = CGPointMake(0.5, 1.0);
        _outerHost.layer.mask = _outerMask;

        // Inner blur container holds realClip (unflipped incoming/edge) + mirrorClip (flipped reflection)
        _blurContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _blurContainer.clipsToBounds = NO;
        _blurContainer.userInteractionEnabled = NO;
        _blurContainer.backgroundColor = [UIColor clearColor];
        [_outerHost addSubview:_blurContainer];

        _realClip = [[UIView alloc] initWithFrame:CGRectZero];
        _realClip.clipsToBounds = YES;
        _realClip.userInteractionEnabled = NO;
        _realClip.backgroundColor = [UIColor clearColor];
        [_blurContainer addSubview:_realClip];

        _mirrorClip = [[UIView alloc] initWithFrame:CGRectZero];
        _mirrorClip.clipsToBounds = YES;
        _mirrorClip.userInteractionEnabled = NO;
        _mirrorClip.backgroundColor = [UIColor clearColor];
        [_blurContainer addSubview:_mirrorClip];

        // Creamy radius-52 Gaussian blur
        if (gClsCAFilter && [gClsCAFilter respondsToSelector:NSSelectorFromString(@"filterWithType:")]) {
            SEL sel = NSSelectorFromString(@"filterWithType:");
            id filter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(gClsCAFilter, sel, @"gaussianBlur");
            if (filter) {
                [filter setValue:@52 forKey:@"inputRadius"];
                [filter setValue:@YES forKey:@"inputNormalizeEdges"];
                _blurContainer.layer.filters = @[filter];
                gUsedBlurFilter = YES;
            }
        }

        if (!gUsedBlurFilter) {
            UIBlurEffect *fx = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            _fallbackBlurView = [[UIVisualEffectView alloc] initWithEffect:fx];
            _fallbackBlurView.userInteractionEnabled = NO;
            [_outerHost addSubview:_fallbackBlurView];
        }

        // Matte dark veil inside outerHost (inherits outerMask -> zero brightness jump at edge)
        _matteVeilView = [[UIView alloc] initWithFrame:CGRectZero];
        _matteVeilView.userInteractionEnabled = NO;
        _matteVeilView.backgroundColor = [UIColor clearColor];
        _matteVeilLayer = [CAGradientLayer layer];
        _matteVeilLayer.colors = @[
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.28].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.38].CGColor,
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.56].CGColor
        ];
        _matteVeilLayer.startPoint = CGPointMake(0.5, 0.0);
        _matteVeilLayer.endPoint = CGPointMake(0.5, 1.0);
        [_matteVeilView.layer addSublayer:_matteVeilLayer];
        [_outerHost addSubview:_matteVeilView];
    }
    return self;
}

- (void)start {
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    } else {
        _displayLink.preferredFramesPerSecond = 60;
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)noteTabBarSeen:(UIView *)tabBar {
    if (!tabBar) return;
    gFoundTabBar = YES;
    self.cachedTabBar = tabBar;
}

- (void)configurePortalObject:(id)obj {
    NSArray<NSString *> *falseSetters = @[
        @"setMatchesPosition:",
        @"setMatchesTransform:",
        @"setMatchesAlpha:",
        @"setHidesSourceView:",
        @"setAllowsHitTesting:"
    ];
    for (NSString *selName in falseSetters) {
        SEL s = NSSelectorFromString(selName);
        if ([obj respondsToSelector:s]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, s, NO);
        }
    }
}

- (void)ensurePortalsForPlayer:(UIView *)player {
    if (!player) return;

    if (gClsUIPortalView) {
        if (!self.portalTop) {
            UIView *pv = [[gClsUIPortalView alloc] initWithFrame:CGRectZero];
            if (pv) {
                pv.userInteractionEnabled = NO;
                [self configurePortalObject:pv];
                [self.realClip addSubview:pv];
                self.portalTop = pv;
                gUsedPortal = YES;
            }
        }
        if (!self.portalBottom) {
            UIView *pv = [[gClsUIPortalView alloc] initWithFrame:CGRectZero];
            if (pv) {
                pv.userInteractionEnabled = NO;
                [self configurePortalObject:pv];
                [self.mirrorClip addSubview:pv];
                self.portalBottom = pv;
                gUsedPortal = YES;
            }
        }
        if (self.currentPortalSource != player) {
            SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
            if (self.portalTop && [self.portalTop respondsToSelector:setSrcSel]) {
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, player);
            }
            if (self.portalBottom && [self.portalBottom respondsToSelector:setSrcSel]) {
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalBottom, setSrcSel, player);
            }
            self.currentPortalSource = player;
        }
    } else if (gClsCAPortalLayer) {
        if (!self.portalTopLayer) {
            CALayer *pl = [gClsCAPortalLayer layer];
            if (pl) {
                [self configurePortalObject:pl];
                [self.realClip.layer addSublayer:pl];
                self.portalTopLayer = pl;
                gUsedPortal = YES;
            }
        }
        if (!self.portalBottomLayer) {
            CALayer *pl = [gClsCAPortalLayer layer];
            if (pl) {
                [self configurePortalObject:pl];
                [self.mirrorClip.layer addSublayer:pl];
                self.portalBottomLayer = pl;
                gUsedPortal = YES;
            }
        }
        if (self.currentPortalSource != player) {
            @try {
                if (self.portalTopLayer) [self.portalTopLayer setValue:player.layer forKey:@"sourceLayer"];
                if (self.portalBottomLayer) [self.portalBottomLayer setValue:player.layer forKey:@"sourceLayer"];
            } @catch (__unused NSException *e) {}
            self.currentPortalSource = player;
        }
    }
}

- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar {
    if (!tabBar) return;

    [self saveAndClearBackgroundColor:tabBar];

    CGFloat tbW = tabBar.bounds.size.width;
    CGFloat tbH = tabBar.bounds.size.height;

    for (UIView *sub in tabBar.subviews) {
        if ([sub isKindOfClass:[UIVisualEffectView class]]) continue;
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"Glass"] || [cls containsString:@"Button"] || [cls containsString:@"Content"]) continue;
        if (sub.frame.size.width >= tbW * 0.85 && sub.frame.size.height >= tbH * 0.55) {
            [self saveAndClearBackgroundColor:sub];
        }
    }

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:tabBar.subviews];
    NSInteger guard = 0;
    while (stack.count > 0 && guard < 150) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        guard++;
        NSString *cls = NSStringFromClass([v class]);
        BOOL isProtected = [cls containsString:@"Glass"] || [cls containsString:@"Button"] || [cls containsString:@"Content"];
        BOOL isBgClass = ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound) ||
                         (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
                         [cls isEqualToString:@"TTKTabBarBlurView"];
        BOOL isHairline = (!isProtected && v.frame.size.height > 0.0 && v.frame.size.height <= 2.5 && v.frame.size.width >= tbW * 0.8);

        if (isBgClass || isHairline) {
            if (!v.hidden) {
                v.hidden = YES;
            }
            [self.hiddenBgViews addObject:v];
        }
        for (UIView *child in v.subviews) {
            [stack addObject:child];
        }
    }

    UIView *parent = tabBar.superview;
    if (parent) {
        for (UIView *sib in parent.subviews) {
            if (sib == tabBar || sib == self.outerHost) continue;
            NSString *cls = NSStringFromClass([sib class]);
            BOOL isBgClass = ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound) ||
                             (gClsTTKTabBarBlurView && [sib isKindOfClass:gClsTTKTabBarBlurView]) ||
                             [cls isEqualToString:@"TTKTabBarBlurView"];
            if (isBgClass) {
                if (!sib.hidden) {
                    sib.hidden = YES;
                }
                [self.hiddenBgViews addObject:sib];
            }
        }
    }
}

- (void)saveAndClearBackgroundColor:(UIView *)view {
    UIColor *bg = view.backgroundColor;
    if (!bg) return;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([bg getRed:&r green:&g blue:&b alpha:&a]) {
        if (a > 0.05 && r < 0.12 && g < 0.12 && b < 0.12) {
            if (!objc_getAssociatedObject(view, kOrigBgColorKey)) {
                objc_setAssociatedObject(view, kOrigBgColorKey, bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            view.backgroundColor = [UIColor clearColor];
            [self.clearedBgColorViews addObject:view];
        }
    }
}

- (void)restoreHiddenBackgroundsAndHideOverlays {
    if (!self.outerHost.hidden) self.outerHost.hidden = YES;

    for (UIView *v in self.hiddenBgViews.allObjects) {
        v.hidden = NO;
    }
    [self.hiddenBgViews removeAllObjects];

    for (UIView *v in self.clearedBgColorViews.allObjects) {
        UIColor *orig = objc_getAssociatedObject(v, kOrigBgColorKey);
        if (orig) {
            v.backgroundColor = orig;
            objc_setAssociatedObject(v, kOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [self.clearedBgColorViews removeAllObjects];
}

- (UIScrollView *)findAncestorScrollViewForPlayer:(UIView *)player inWindow:(UIWindow *)win {
    CGFloat winH = win.bounds.size.height;
    UIView *cur = player.superview;
    while (cur && cur != win) {
        if ([cur isKindOfClass:[UIScrollView class]] && cur.bounds.size.height > winH * 0.5) {
            return (UIScrollView *)cur;
        }
        cur = cur.superview;
    }
    return nil;
}

- (UIView *)selectBestPlayerFromCandidates:(NSArray<UIView *> *)candidates inWindow:(UIWindow *)win edge:(CGFloat)edge {
    if (candidates.count == 0) return nil;
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGPoint probePt = CGPointMake(winW * 0.5, edge - 2.0);

    // 1. Prefer any player covering the bottom edge probe (with largest origin.y if multiple -> incoming cell)
    UIView *bestCovering = nil;
    CGFloat bestCoveringOriginY = -CGFLOAT_MAX;

    // 2. Fallback: player intersecting [edge - 60, winH] closest to edge
    UIView *bestIntersecting = nil;
    CGFloat bestIntersectDist = CGFLOAT_MAX;

    // 3. Last resort: closest overall
    UIView *closestOverall = nil;
    CGFloat bestOverallDist = CGFLOAT_MAX;

    for (UIView *v in candidates) {
        CGRect r = [v convertRect:v.bounds toView:win];
        if (CGRectContainsPoint(r, probePt) && r.origin.y <= edge) {
            if (!bestCovering || r.origin.y > bestCoveringOriginY) {
                bestCovering = v;
                bestCoveringOriginY = r.origin.y;
            }
        }

        CGFloat dist = fabs(CGRectGetMaxY(r) - edge);
        if (CGRectGetMaxY(r) >= edge - 60.0 && r.origin.y <= winH) {
            if (dist < bestIntersectDist) {
                bestIntersectDist = dist;
                bestIntersecting = v;
            }
        }
        if (dist < bestOverallDist) {
            bestOverallDist = dist;
            closestOverall = v;
        }
    }

    return bestCovering ?: (bestIntersecting ?: closestOverall);
}

- (UIView *)pickActivePlayerInWindow:(UIWindow *)win {
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGFloat edge = (gSettledEdge > 100.0) ? gSettledEdge : (winH - 84.0);
    CGRect searchBounds = CGRectMake(0.0, 0.0, winW, winH + 100.0);

    NSMutableArray<UIView *> *containerCandidates = [NSMutableArray array];
    NSMutableArray<UIView *> *fallbackCandidates = [NSMutableArray array];

    for (UIView *v in gAllPlayers.allObjects) {
        if (v.window != win || v.hidden || v.alpha < 0.05) continue;
        CGRect r = [v convertRect:v.bounds toView:win];
        if (r.size.height <= winH * 0.45 || !CGRectIntersectsRect(r, searchBounds)) continue;

        if (gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) {
            [containerCandidates addObject:v];
        } else if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) {
            [fallbackCandidates addObject:v];
        }
    }

    UIView *bestContainer = [self selectBestPlayerFromCandidates:containerCandidates inWindow:win edge:edge];
    UIView *bestFallback = [self selectBestPlayerFromCandidates:fallbackCandidates inWindow:win edge:edge];

    if (bestContainer) {
        CGRect r = [bestContainer convertRect:bestContainer.bounds toView:win];
        if (CGRectGetMaxY(r) >= winH - 4.0 && bestFallback) {
            CGRect fr = [bestFallback convertRect:bestFallback.bounds toView:win];
            if (CGRectGetMaxY(fr) < winH - 4.0) {
                return bestFallback;
            }
        }
        return bestContainer;
    }
    return bestFallback;
}

- (void)scanProgressBarsInScrollView:(UIWindow *)win {
    UIScrollView *sv = self.cachedFeedScrollView;
    if (!sv || sv.window != win) return;

    NSMutableArray<UIView *> *stack = [NSMutableArray array];
    if ([sv isKindOfClass:[UITableView class]]) {
        NSArray<UITableViewCell *> *cells = [(UITableView *)sv visibleCells];
        if (cells.count > 0) {
            [stack addObjectsFromArray:cells];
        } else {
            [stack addObjectsFromArray:sv.subviews];
        }
    } else {
        [stack addObjectsFromArray:sv.subviews];
    }

    NSInteger visited = 0;
    while (stack.count > 0 && visited < 350) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (LGFIsFeedProgressBar(v, win)) {
            LGFTrackProgressBar(v);
        }
        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
}

- (void)searchViewTreeInWindow:(UIWindow *)win {
    if (!win) return;

    UIView *foundTabBar = nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:win];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 650) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (v == self.outerHost) continue;

        if (LGFIsFeedProgressBar(v, win)) {
            LGFTrackProgressBar(v);
        }

        if ((gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) ||
            (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView])) {
            [gAllPlayers addObject:v];
            gFoundPlayer = YES;
        }

        if (v.hidden || v.alpha < 0.05) continue;

        if (!foundTabBar) {
            if ((gClsTTKTabBar && [v isKindOfClass:gClsTTKTabBar]) ||
                [v isKindOfClass:[UITabBar class]]) {
                foundTabBar = v;
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    if (foundTabBar) {
        gFoundTabBar = YES;
        self.cachedTabBar = foundTabBar;
    }
}

- (void)tick {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;

    UIWindow *win = LGFKeyWindow();
    if (!win) return;

    CFTimeInterval now = CACurrentMediaTime();
    BOOL missingTabBar = !self.cachedTabBar || self.cachedTabBar.window != win;
    if (missingTabBar || (now - self.lastTreeSearchTime >= 0.50)) {
        self.lastTreeSearchTime = now;
        [self searchViewTreeInWindow:win];
    }

    UIView *tabBar = self.cachedTabBar;
    UIView *player = [self pickActivePlayerInWindow:win];
    if (player && (!self.cachedFeedScrollView || self.cachedFeedScrollView.window != win)) {
        UIScrollView *sv = [self findAncestorScrollViewForPlayer:player inWindow:win];
        if (sv) {
            self.cachedFeedScrollView = sv;
        }
    }

    UIScrollView *feedSV = self.cachedFeedScrollView;

    // Immediately restore when leaving the video feed (Inbox, Profile, modal, etc.)
    if (!tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.05 ||
        !feedSV || feedSV.window != win || feedSV.hidden || feedSV.alpha < 0.05) {
        self.consecutivePlayerMisses = 0;
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    if (!player || player.window != win || player.hidden || player.alpha < 0.05) {
        self.consecutivePlayerMisses++;
        if (self.consecutivePlayerMisses >= 12) {
            [self restoreHiddenBackgroundsAndHideOverlays];
        }
        return;
    }
    self.consecutivePlayerMisses = 0;
    gFoundPlayer = YES;

    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGFloat tabBarTop = CGRectGetMinY([tabBar convertRect:tabBar.bounds toView:win]);

    CGFloat playerMaxY = CGRectGetMaxY(playerRectInWin);
    if (fabs(playerRectInWin.origin.y) <= 4.0 && playerMaxY < winH - 4.0 && playerMaxY > winH - 180.0) {
        gSettledEdge = playerMaxY;
    } else if (gSettledEdge <= 100.0 && tabBarTop > 100.0 && tabBarTop < winH - 4.0) {
        gSettledEdge = tabBarTop;
    }

    CGFloat edge = gSettledEdge;
    if (playerRectInWin.size.height <= winH * 0.5 || edge >= winH - 4.0 || edge <= 100.0) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    UIView *host = tabBar.superview;
    if (!host) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    [self hideTikTokTabBarBackgrounds:tabBar];
    [self ensurePortalsForPlayer:player];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (self.outerHost.superview != host) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.outerHost] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    }

    // Only 10pt overlap above edge so bottom captions/music text stay 100% sharp
    CGFloat overlap = 10.0;
    CGFloat hostTopY = MAX(0.0, edge - overlap);
    CGFloat actualOverlap = edge - hostTopY;
    CGFloat totalH = MAX(1.0, winH - hostTopY);

    CGRect outerWinRect = CGRectMake(0.0, hostTopY, winW, totalH);
    CGRect outerHostRect = [win convertRect:outerWinRect toView:host];
    self.outerHost.frame = outerHostRect;
    self.outerHost.hidden = NO;

    self.outerMask.frame = self.outerHost.bounds;
    CGFloat ovRatio = MIN(0.70, actualOverlap / totalH);
    self.outerMask.locations = @[
        @0.0,
        @(0.40 * ovRatio),
        @(0.85 * ovRatio),
        @(MIN(0.98, 1.35 * ovRatio)),
        @1.0
    ];

    self.blurContainer.frame = self.outerHost.bounds;
    if (self.fallbackBlurView) {
        self.fallbackBlurView.frame = self.outerHost.bounds;
    }

    self.matteVeilView.frame = self.outerHost.bounds;
    self.matteVeilLayer.frame = self.matteVeilView.bounds;
    self.matteVeilLayer.locations = @[@0.0, @(ovRatio), @1.0];

    CGFloat py = playerRectInWin.origin.y;
    CGFloat playerW = playerRectInWin.size.width;
    CGFloat playerH = playerRectInWin.size.height;
    CGFloat pMaxY = py + playerH;
    CGFloat playerMidX = CGRectGetMidX(playerRectInWin);
    CGFloat realBottomInHost = MIN(totalH, MAX(0.0, pMaxY - hostTopY));

    self.realClip.frame = CGRectMake(0.0, 0.0, winW, realBottomInHost);
    self.mirrorClip.frame = CGRectMake(0.0, realBottomInHost, winW, MAX(0.0, totalH - realBottomInHost));

    CGFloat topCenterY = (py - hostTopY) + playerH * 0.5;
    if (self.portalTop) {
        self.portalTop.transform = CGAffineTransformIdentity;
        self.portalTop.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalTop.center = CGPointMake(playerMidX, topCenterY);
    } else if (self.portalTopLayer) {
        self.portalTopLayer.transform = CATransform3DIdentity;
        self.portalTopLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalTopLayer.position = CGPointMake(playerMidX, topCenterY);
    }

    if (self.portalBottom) {
        self.portalBottom.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottom.center = CGPointMake(playerMidX, playerH * 0.5);
        self.portalBottom.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (self.portalBottomLayer) {
        self.portalBottomLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottomLayer.position = CGPointMake(playerMidX, playerH * 0.5);
        self.portalBottomLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    [CATransaction commit];
}

@end

// ============================================================================
// Notification Listener for TikTok Native Scrubbing
// ============================================================================

@interface LGFNotificationListener : NSObject
+ (instancetype)shared;
- (void)registerObservers;
@end

@implementation LGFNotificationListener

+ (instancetype)shared {
    static LGFNotificationListener *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [LGFNotificationListener new];
    });
    return inst;
}

- (void)registerObservers {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(onScrubStart:) name:@"TTKFeedProgressSliderTouchWillStart" object:nil];
    [nc addObserver:self selector:@selector(onScrubStart:) name:@"TTKFeedProgressSliderTouchBegan" object:nil];
    [nc addObserver:self selector:@selector(onSlidingStatusChanged:) name:@"TTKAutoScrollCellProgressBarSlidingStatusChanged" object:nil];
}

- (void)onScrubStart:(NSNotification *)note {
    LGFSetScrubbing(YES);
}

- (void)onSlidingStatusChanged:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    if (!info || info.count == 0) return;

    BOOL foundBool = NO;
    BOOL isSliding = NO;
    for (id val in info.allValues) {
        if ([val isKindOfClass:[NSNumber class]]) {
            foundBool = YES;
            if ([(NSNumber *)val boolValue]) {
                isSliding = YES;
                break;
            }
        }
    }
    if (!foundBool) return;

    if (isSliding) {
        LGFSetScrubbing(YES);
    } else if (gActiveScrubTouches.count == 0) {
        LGFScheduleHideScrubber();
    }
}

@end

// ============================================================================
// Objective-C Method Swizzling (UIView layoutSubviews/didMoveToWindow, UIWindow sendEvent:)
// ============================================================================

static void (*orig_UIView_layoutSubviews)(id, SEL) = NULL;
static void (*orig_UIView_didMoveToWindow)(id, SEL) = NULL;
static void (*orig_UIWindow_sendEvent)(id, SEL, UIEvent *) = NULL;

static void LGFHandleTrackedView(UIView *view, BOOL isLayout) {
    if (gClsTTKTabBar && [view isKindOfClass:gClsTTKTabBar]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:view];
    } else if (!gClsTTKTabBar && [view isKindOfClass:[UITabBar class]]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:view];
    } else if ((gClsTTKFeedPlayerContainer && [view isKindOfClass:gClsTTKFeedPlayerContainer]) ||
               (gClsAWEVideoPlayerView && [view isKindOfClass:gClsAWEVideoPlayerView])) {
        [gAllPlayers addObject:view];
        gFoundPlayer = YES;
    } else if (LGFIsFeedProgressBar(view, view.window)) {
        LGFTrackProgressBar(view);
        if (isLayout && gIsScrubbing) {
            LGFStyleProgressBarWhite(view);
        }
    }
}

static void lgf_UIView_layoutSubviews(UIView *self, SEL _cmd) {
    if (orig_UIView_layoutSubviews) {
        orig_UIView_layoutSubviews(self, _cmd);
    }
    LGFHandleTrackedView(self, YES);
}

static void lgf_UIView_didMoveToWindow(UIView *self, SEL _cmd) {
    if (orig_UIView_didMoveToWindow) {
        orig_UIView_didMoveToWindow(self, _cmd);
    }
    if (self.window) {
        LGFHandleTrackedView(self, NO);
    }
}

static void lgf_UIWindow_sendEvent(UIWindow *self, SEL _cmd, UIEvent *event) {
    if (orig_UIWindow_sendEvent) {
        orig_UIWindow_sendEvent(self, _cmd, event);
    }

    if (!event || event.type != UIEventTypeTouches) return;

    NSSet<UITouch *> *touches = [event touchesForWindow:self];
    if (touches.count == 0) return;

    BOOL touchEndedOrCancelled = NO;

    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan: {
                CGPoint pt = [touch locationInView:self];
                objc_setAssociatedObject(touch, kTouchStartPtKey, [NSValue valueWithCGPoint:pt], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

                if (gSettledEdge > 100.0 && pt.y >= gSettledEdge - 48.0 && pt.y <= gSettledEdge + 16.0) {
                    [[LGFEdgeBlurManager shared] scanProgressBarsInScrollView:self];
                }

                NSArray<UIView *> *bars = gTrackedProgressBars.allObjects;
                for (UIView *bar in bars) {
                    if (bar.window != self) continue;
                    CGRect barRect = [bar convertRect:bar.bounds toView:self];
                    CGRect expanded = CGRectInset(barRect, -12.0, -30.0);
                    if (CGRectContainsPoint(expanded, pt)) {
                        [gCandidateScrubTouches addObject:touch];
                        if (gSettledEdge <= 100.0 || (pt.y >= gSettledEdge - 32.0 && pt.y <= gSettledEdge + 14.0)) {
                            [gActiveScrubTouches addObject:touch];
                            LGFSetScrubbing(YES);
                        }
                        break;
                    }
                }
                break;
            }
            case UITouchPhaseMoved:
            case UITouchPhaseStationary: {
                if ([gCandidateScrubTouches containsObject:touch] || [gActiveScrubTouches containsObject:touch]) {
                    NSValue *startVal = objc_getAssociatedObject(touch, kTouchStartPtKey);
                    if (startVal) {
                        CGPoint startPt = [startVal CGPointValue];
                        CGPoint pt = [touch locationInView:self];
                        CGFloat dx = fabs(pt.x - startPt.x);
                        CGFloat dy = fabs(pt.y - startPt.y);

                        if (dy > 16.0 && dy > dx * 1.4) {
                            [gActiveScrubTouches removeObject:touch];
                            [gCandidateScrubTouches removeObject:touch];
                            if (gActiveScrubTouches.count == 0) {
                                LGFSetScrubbing(NO);
                            }
                        } else if (dx >= 4.0 && dx >= dy) {
                            [gActiveScrubTouches addObject:touch];
                            LGFSetScrubbing(YES);
                        }
                    }
                }
                break;
            }
            case UITouchPhaseEnded:
            case UITouchPhaseCancelled: {
                if ([gCandidateScrubTouches containsObject:touch] || [gActiveScrubTouches containsObject:touch]) {
                    [gCandidateScrubTouches removeObject:touch];
                    [gActiveScrubTouches removeObject:touch];
                    touchEndedOrCancelled = YES;
                }
                break;
            }
            default:
                break;
        }
    }

    if (touchEndedOrCancelled && gActiveScrubTouches.count == 0) {
        LGFScheduleHideScrubber();
    }
}

static void LGFSwizzle(Class cls, SEL sel, IMP replacement, IMP *originalOut) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    IMP orig = method_setImplementation(m, replacement);
    if (originalOut) *originalOut = orig;
}

// ============================================================================
// Diagnostic Banner (shown 4s after launch for 2.5s)
// ============================================================================

static void LGFShowDiagnosticBanner(void) {
    NSString *status = [NSString stringWithFormat:
        @"LGF v4 | tabBar %@ | player %@ | progress %@ | portal %@ | blurFilter %@",
        gFoundTabBar ? @"✓" : @"✗",
        gFoundPlayer ? @"✓" : @"✗",
        gFoundProgress ? @"✓" : @"✗",
        gUsedPortal ? @"✓" : @"✗",
        gUsedBlurFilter ? @"✓" : @"✗"
    ];
    NSLog(@"[LiquidGlassEdgeFix] %@", status);

    UIWindow *win = LGFKeyWindow();
    if (!win) return;

    UILabel *banner = [[UILabel alloc] initWithFrame:CGRectZero];
    banner.text = status;
    banner.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    banner.textColor = [UIColor whiteColor];
    banner.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
    banner.textAlignment = NSTextAlignmentCenter;
    banner.numberOfLines = 2;
    banner.layer.cornerRadius = 10.0;
    banner.layer.masksToBounds = YES;
    banner.userInteractionEnabled = NO;

    CGFloat topInset = MAX(win.safeAreaInsets.top, 44.0) + 6.0;
    CGFloat maxW = win.bounds.size.width - 24.0;
    CGSize fit = [banner sizeThatFits:CGSizeMake(maxW - 16.0, 60.0)];
    CGFloat w = MIN(maxW, fit.width + 20.0);
    CGFloat h = MAX(28.0, fit.height + 12.0);
    banner.frame = CGRectMake((win.bounds.size.width - w) * 0.5, topInset, w, h);
    banner.alpha = 0.0;
    [win addSubview:banner];

    [UIView animateWithDuration:0.25 animations:^{
        banner.alpha = 1.0;
    } completion:^(__unused BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.30 animations:^{
                banner.alpha = 0.0;
            } completion:^(__unused BOOL done) {
                [banner removeFromSuperview];
            }];
        });
    }];
}

__attribute__((constructor))
static void LGFInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LGFInitCachedClasses();
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"GTokForceProgressBar"];

        LGFSwizzle([UIView class], @selector(layoutSubviews), (IMP)lgf_UIView_layoutSubviews, (IMP *)&orig_UIView_layoutSubviews);
        LGFSwizzle([UIView class], @selector(didMoveToWindow), (IMP)lgf_UIView_didMoveToWindow, (IMP *)&orig_UIView_didMoveToWindow);
        LGFSwizzle([UIWindow class], @selector(sendEvent:), (IMP)lgf_UIWindow_sendEvent, (IMP *)&orig_UIWindow_sendEvent);

        [[LGFNotificationListener shared] registerObservers];
        [[LGFEdgeBlurManager shared] start];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGFShowDiagnosticBanner();
        });
    });
}
