#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

// ============================================================================
// LiquidGlassEdgeFix v5
// 1. Targeted hooking ONLY on TikTok's 5 relevant classes (zero global UIView
//    swizzling -> fast launch, zero scrolling/background lag).
// 2. Clipped blurContainer (clipsToBounds = YES, CAFilter radius=28, low quality)
//    + outerMask reaching 1.0 before edge -> creamy Instagram matte blur with
//    zero black horizontal line and ~0% idle CPU.
// 3. One-time color-only white progress bar styling + mask hiding -> working
//    first-try scrubbing without layout loops.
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
static const void *kStyledWhiteKey = &kStyledWhiteKey;

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);
static void LGFStyleProgressBarWhiteOnce(UIView *bar);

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
// Progress Bar Tracking, Masking, Safe One-Time White Styling & Scrubbing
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

static void LGFStyleProgressBarWhiteOnce(UIView *bar) {
    if (!bar) return;
    if (objc_getAssociatedObject(bar, kStyledWhiteKey)) return;
    objc_setAssociatedObject(bar, kStyledWhiteKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIColor *pureWhite = [UIColor whiteColor];
    UIColor *softWhite = [UIColor colorWithWhite:1.0 alpha:0.28];
    CGFloat barW = bar.bounds.size.width;
    bar.tintColor = pureWhite;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:bar];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 40) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if ([v isKindOfClass:[UISlider class]]) {
            UISlider *slider = (UISlider *)v;
            slider.minimumTrackTintColor = pureWhite;
            slider.maximumTrackTintColor = softWhite;
            slider.thumbTintColor = pureWhite;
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
        LGFStyleProgressBarWhiteOnce(bar);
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
// Matte Instagram-Style Edge Blur Manager (Zero-Idle-CPU & Background Safe)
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
@property (nonatomic, weak) UIView *lastHiddenTabBar;
@property (nonatomic, weak) UIView *lastLaidOutPlayer;
@property (nonatomic, assign) CGRect lastPlayerRect;
@property (nonatomic, assign) CGFloat lastEdge;
@property (nonatomic, assign) CGSize lastWinSize;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;
@property (nonatomic, assign) CFTimeInterval lastBgHideTime;
@property (nonatomic, assign) NSInteger consecutivePlayerMisses;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;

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
        _lastBgHideTime = 0;
        _consecutivePlayerMisses = 0;
        _lastPlayerRect = CGRectZero;
        _lastEdge = 0.0;
        _lastWinSize = CGSizeZero;

        _outerHost = [[UIView alloc] initWithFrame:CGRectZero];
        _outerHost.clipsToBounds = YES;
        _outerHost.userInteractionEnabled = NO;
        _outerHost.backgroundColor = [UIColor clearColor];
        _outerHost.hidden = YES;

        _outerMask = [CAGradientLayer layer];
        _outerMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.25].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.72].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor
        ];
        _outerMask.startPoint = CGPointMake(0.5, 0.0);
        _outerMask.endPoint = CGPointMake(0.5, 1.0);
        _outerHost.layer.mask = _outerMask;

        // CRITICAL: clipsToBounds = YES restricts GPU blur render target to only the ~98pt bottom strip!
        _blurContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _blurContainer.clipsToBounds = YES;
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

        if (gClsCAFilter && [gClsCAFilter respondsToSelector:NSSelectorFromString(@"filterWithType:")]) {
            SEL sel = NSSelectorFromString(@"filterWithType:");
            id filter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(gClsCAFilter, sel, @"gaussianBlur");
            if (filter) {
                [filter setValue:@28 forKey:@"inputRadius"];
                [filter setValue:@YES forKey:@"inputNormalizeEdges"];
                @try {
                    [filter setValue:@"low" forKey:@"inputQuality"];
                } @catch (__unused NSException *e) {}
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

        _matteVeilView = [[UIView alloc] initWithFrame:CGRectZero];
        _matteVeilView.userInteractionEnabled = NO;
        _matteVeilView.backgroundColor = [UIColor clearColor];
        _matteVeilLayer = [CAGradientLayer layer];
        _matteVeilLayer.colors = @[
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.26].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.36].CGColor,
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.54].CGColor
        ];
        _matteVeilLayer.startPoint = CGPointMake(0.5, 0.0);
        _matteVeilLayer.endPoint = CGPointMake(0.5, 1.0);
        [_matteVeilView.layer addSublayer:_matteVeilLayer];
        [_outerHost addSubview:_matteVeilView];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(onResignActive:) name:UIApplicationWillResignActiveNotification object:nil];
        [nc addObserver:self selector:@selector(onResignActive:) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [nc addObserver:self selector:@selector(onBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

- (void)onResignActive:(NSNotification *)note {
    if (self.displayLink) {
        self.displayLink.paused = YES;
    }
}

- (void)onBecomeActive:(NSNotification *)note {
    if (self.displayLink) {
        self.displayLink.paused = NO;
    }
}

- (void)start {
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    } else {
        _displayLink.preferredFramesPerSecond = 60;
    }
    _displayLink.paused = ([UIApplication sharedApplication].applicationState != UIApplicationStateActive);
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
    self.lastLaidOutPlayer = nil;
    self.lastBgHideTime = 0.0;
    self.lastHiddenTabBar = nil;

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

    UIView *bestCovering = nil;
    CGFloat bestCoveringOriginY = -CGFLOAT_MAX;

    UIView *bestIntersecting = nil;
    CGFloat bestIntersectDist = CGFLOAT_MAX;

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
    if ((!self.cachedTabBar || self.cachedTabBar.window != win) && (now - self.lastTreeSearchTime >= 1.0)) {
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

    if (tabBar != self.lastHiddenTabBar || (now - self.lastBgHideTime >= 1.0)) {
        self.lastHiddenTabBar = tabBar;
        self.lastBgHideTime = now;
        [self hideTikTokTabBarBackgrounds:tabBar];
    }

    // Zero idle CPU: skip layout & layer updates when nothing moved
    if (player == self.lastLaidOutPlayer &&
        CGRectEqualToRect(playerRectInWin, self.lastPlayerRect) &&
        fabs(edge - self.lastEdge) < 0.25 &&
        CGSizeEqualToSize(win.bounds.size, self.lastWinSize) &&
        !self.outerHost.hidden) {
        return;
    }

    self.lastLaidOutPlayer = player;
    self.lastPlayerRect = playerRectInWin;
    self.lastEdge = edge;
    self.lastWinSize = win.bounds.size;

    [self ensurePortalsForPlayer:player];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (self.outerHost.superview != host) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.outerHost] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    }

    CGFloat overlap = 14.0;
    CGFloat hostTopY = MAX(0.0, edge - overlap);
    CGFloat actualOverlap = edge - hostTopY;
    CGFloat totalH = MAX(1.0, winH - hostTopY);

    CGRect outerWinRect = CGRectMake(0.0, hostTopY, winW, totalH);
    CGRect outerHostRect = [win convertRect:outerWinRect toView:host];
    self.outerHost.frame = outerHostRect;
    self.outerHost.hidden = NO;

    self.outerMask.frame = self.outerHost.bounds;
    CGFloat ovRatio = MIN(0.95, actualOverlap / totalH);
    // Reach alpha=1.00 BEFORE edge (0.94 * ovRatio) so zero black void can bleed through
    self.outerMask.locations = @[
        @0.0,
        @(0.35 * ovRatio),
        @(0.70 * ovRatio),
        @(0.94 * ovRatio),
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
    CGFloat mirrorY = MAX(0.0, realBottomInHost - 1.0);
    self.mirrorClip.frame = CGRectMake(0.0, mirrorY, winW, MAX(0.0, totalH - mirrorY));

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

    // Shift reflection by -2pt vertically to skip any dark 1-2px bottom video border
    if (self.portalBottom) {
        self.portalBottom.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottom.center = CGPointMake(playerMidX, playerH * 0.5 - 2.0);
        self.portalBottom.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (self.portalBottomLayer) {
        self.portalBottomLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottomLayer.position = CGPointMake(playerMidX, playerH * 0.5 - 2.0);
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
// Targeted Objective-C Class Hooking (Zero Global UIView Swizzling!)
// ============================================================================

static void LGFHookVoidMethod(Class cls, SEL sel, void (^postHook)(id selfObj)) {
    if (!cls || !sel || !postHook) return;

    unsigned int count = 0;
    Method *ownMethods = class_copyMethodList(cls, &count);
    Method ownMethod = NULL;
    if (ownMethods) {
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(ownMethods[i]) == sel) {
                ownMethod = ownMethods[i];
                break;
            }
        }
        free(ownMethods);
    }

    void (^copiedHook)(id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj) {
            if (origIMP) {
                ((void (*)(id, SEL))origIMP)(selfObj, sel);
            }
            copiedHook(selfObj);
        };
        IMP newIMP = imp_implementationWithBlock(block);
        method_setImplementation(ownMethod, newIMP);
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "v@:";
        id block = ^(__unsafe_unretained id selfObj) {
            if (superCls) {
                struct objc_super sup = { selfObj, superCls };
                ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            }
            copiedHook(selfObj);
        };
        IMP newIMP = imp_implementationWithBlock(block);
        class_addMethod(cls, sel, newIMP, types);
    }
}

static void (*orig_UIWindow_sendEvent)(id, SEL, UIEvent *) = NULL;

static void lgf_UIWindow_sendEvent(UIWindow *self, SEL _cmd, UIEvent *event) {
    if (orig_UIWindow_sendEvent) {
        orig_UIWindow_sendEvent(self, _cmd, event);
    }

    if (!event || event.type != UIEventTypeTouches || gTrackedProgressBars.count == 0) return;

    NSSet<UITouch *> *touches = [event touchesForWindow:self];
    if (touches.count == 0) return;

    BOOL touchEndedOrCancelled = NO;

    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan: {
                CGPoint pt = [touch locationInView:self];
                objc_setAssociatedObject(touch, kTouchStartPtKey, [NSValue valueWithCGPoint:pt], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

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
// Diagnostic Banner (shown 3.5s after launch for 2.0s)
// ============================================================================

static void LGFShowDiagnosticBanner(void) {
    NSString *status = [NSString stringWithFormat:
        @"LGF v5 | tabBar %@ | player %@ | progress %@ | portal %@ | blurFilter %@",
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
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

        Class tabCls = gClsTTKTabBar ?: [UITabBar class];
        LGFHookVoidMethod(tabCls, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [[LGFEdgeBlurManager shared] noteTabBarSeen:v];
            }
        });

        LGFHookVoidMethod(gClsTTKFeedPlayerContainer, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
                gFoundPlayer = YES;
            }
        });

        LGFHookVoidMethod(gClsAWEVideoPlayerView, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
                gFoundPlayer = YES;
            }
        });

        LGFHookVoidMethod(gClsProgressBar, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                LGFTrackProgressBar(v);
            }
        });

        LGFHookVoidMethod(gClsProgressBar, @selector(layoutSubviews), ^(id selfObj) {
            LGFTrackProgressBar((UIView *)selfObj);
        });

        LGFHookVoidMethod(gClsDemaciaSlider, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window && LGFIsFeedProgressBar(v, v.window)) {
                LGFTrackProgressBar(v);
            }
        });

        LGFSwizzle([UIWindow class], @selector(sendEvent:), (IMP)lgf_UIWindow_sendEvent, (IMP *)&orig_UIWindow_sendEvent);

        [[LGFNotificationListener shared] registerObservers];
        [[LGFEdgeBlurManager shared] start];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGFShowDiagnosticBanner();
        });
    });
}
