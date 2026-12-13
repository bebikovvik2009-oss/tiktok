#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>

// ============================================================================
// LiquidGlassEdgeFix v6 (FINAL)
// 1. No startup diagnostic banner.
// 2. Zero stock Liquid Glass dock flicker & zero black flash when dismissing
//    Comments / Settings (enforces GTok's exported glass/organizer functions
//    directly on TTKTabBar hooks & preserves blur while feed scrollView stays).
// 3. Automatic black-bottom video detection (AVPlayerLayer videoRect + child
//    render layers) — hides blurred continuation when video ends above dock.
// 4. Instagram-style compact hotbar on scroll (shrinks dock + hides labels)
//    with a native ON/OFF toggle inside GTok Settings.
// 5. Silent white progress bar when scrubbing, invisible when idle.
// ============================================================================

typedef void (*LGFGTokTabBarFn)(UIView *);

static NSString *const kLGFCompactOnScrollKey = @"LGFCompactTabBarOnScroll";

// Cached runtime classes & GTok symbols
static Class gClsTTKTabBar = Nil;
static Class gClsTTKFeedPlayerContainer = Nil;
static Class gClsAWEVideoPlayerView = Nil;
static Class gClsProgressBar = Nil;
static Class gClsDemaciaSlider = Nil;
static Class gClsTTKTabBarBlurView = Nil;
static Class gClsUIPortalView = Nil;
static Class gClsCAPortalLayer = Nil;
static Class gClsCAFilter = Nil;
static Class gClsAVPlayerLayer = Nil;
static Class gClsGTokSettingsVC = Nil;
static Class gClsGTokTabBarGlassVC = Nil;
static Class gClsGTokTabBarOrganizerVC = Nil;

static LGFGTokTabBarFn gGTokGlassApply = NULL;
static LGFGTokTabBarFn gGTokOrganizerLayout = NULL;
static BOOL gApplyingGTokStyle = NO;

// Shared state
static CGFloat gSettledEdge = 0.0;
static NSHashTable<UIView *> *gAllPlayers = nil;
static NSHashTable<UISwitch *> *gSettingsSwitches = nil;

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
static const void *kLGFSettingsCardAttachedKey = &kLGFSettingsCardAttachedKey;

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);
static void LGFStyleProgressBarWhiteOnce(UIView *bar);
static void LGFEnforceGTokGlassStyle(UIView *tabBar);

static BOOL LGFCompactOnScrollEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kLGFCompactOnScrollKey];
}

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
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{
            kLGFCompactOnScrollKey: @YES
        }];

        gClsTTKTabBar = NSClassFromString(@"TTKTabBar");
        gClsTTKFeedPlayerContainer = NSClassFromString(@"TTKFeedPlayerContainerView");
        gClsAWEVideoPlayerView = NSClassFromString(@"AWEVideoPlayerView");
        gClsProgressBar = NSClassFromString(@"AWEFeedPlayerBottomProgressBar");
        gClsDemaciaSlider = NSClassFromString(@"AWEDemaciaPlayerProgressSlider");
        gClsTTKTabBarBlurView = NSClassFromString(@"TTKTabBarBlurView");
        gClsUIPortalView = NSClassFromString(@"_UIPortalView");
        gClsCAPortalLayer = NSClassFromString(@"CAPortalLayer");
        gClsCAFilter = NSClassFromString(@"CAFilter");
        gClsAVPlayerLayer = NSClassFromString(@"AVPlayerLayer");

        gClsGTokSettingsVC = NSClassFromString(@"GTokSettingsViewController");
        gClsGTokTabBarGlassVC = NSClassFromString(@"GTokTabBarGlassViewController");
        gClsGTokTabBarOrganizerVC = NSClassFromString(@"GTokTabBarOrganizerViewController");

        gGTokGlassApply = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "_Z20GTokTabBarGlassApplyP6UIView");
        if (!gGTokGlassApply) {
            gGTokGlassApply = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "__Z20GTokTabBarGlassApplyP6UIView");
        }
        gGTokOrganizerLayout = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "_Z28GTokTabBarOrganizerLayoutBarP6UIView");
        if (!gGTokOrganizerLayout) {
            gGTokOrganizerLayout = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "__Z28GTokTabBarOrganizerLayoutBarP6UIView");
        }

        gAllPlayers = [NSHashTable weakObjectsHashTable];
        gSettingsSwitches = [NSHashTable weakObjectsHashTable];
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
// Actual Rendered Video Bottom Detection (Stops Blur on Black-Bottom Videos)
// ============================================================================

static BOOL LGFIsVideoRenderLayer(CALayer *layer) {
    if (!layer) return NO;
    if (gClsAVPlayerLayer && [layer isKindOfClass:gClsAVPlayerLayer]) return YES;
    NSString *cls = NSStringFromClass([layer class]);
    return ([cls containsString:@"Metal"] ||
            [cls containsString:@"EAGL"] ||
            [cls containsString:@"AVPlayerLayer"] ||
            [cls containsString:@"SampleBufferDisplayLayer"]);
}

static BOOL LGFIsVideoRenderView(UIView *v) {
    if (!v) return NO;
    if ([v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image != nil) return YES;
    if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) return YES;
    NSString *cls = NSStringFromClass([v class]);
    return ([cls containsString:@"Render"] ||
            [cls containsString:@"Metal"] ||
            [cls containsString:@"VideoView"] ||
            [cls containsString:@"PlayerView"] ||
            [cls containsString:@"GLView"]);
}

static CGFloat LGFActualVideoBottomY(UIView *player, UIWindow *win) {
    if (!player || !win) return 0.0;
    CGRect pr = [player convertRect:player.bounds toView:win];
    CGFloat videoMaxY = CGRectGetMaxY(pr);
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:player];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 30) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (v.hidden || v.alpha < 0.05) continue;

        CGRect vrInWin = [v convertRect:v.bounds toView:win];
        if (vrInWin.size.width < winW * 0.55 || vrInWin.size.height < winH * 0.20) continue;

        SEL videoRectSel = NSSelectorFromString(@"videoRect");
        if (gClsAVPlayerLayer && [v.layer isKindOfClass:gClsAVPlayerLayer] &&
            [v.layer respondsToSelector:videoRectSel]) {
            CGRect vr = ((CGRect (*)(id, SEL))objc_msgSend)(v.layer, videoRectSel);
            if (!CGRectIsEmpty(vr) && vr.size.width >= winW * 0.55 && vr.size.height > winH * 0.20) {
                CGRect mapped = [v convertRect:vr toView:win];
                CGFloat mMaxY = CGRectGetMaxY(mapped);
                if (mMaxY > winH * 0.45 && mMaxY < videoMaxY) {
                    videoMaxY = mMaxY;
                }
            }
        }

        for (CALayer *sublayer in v.layer.sublayers) {
            if (sublayer.hidden || sublayer.opacity < 0.05) continue;
            if (!LGFIsVideoRenderLayer(sublayer)) continue;

            CGRect targetLocal = sublayer.bounds;
            BOOL hasVideoRect = NO;
            if (gClsAVPlayerLayer && [sublayer isKindOfClass:gClsAVPlayerLayer] &&
                [sublayer respondsToSelector:videoRectSel]) {
                CGRect vr = ((CGRect (*)(id, SEL))objc_msgSend)(sublayer, videoRectSel);
                if (!CGRectIsEmpty(vr) && vr.size.height > winH * 0.20) {
                    targetLocal = vr;
                    hasVideoRect = YES;
                }
            }

            CGRect mapped = hasVideoRect
                ? [sublayer convertRect:targetLocal toLayer:win.layer]
                : [v.layer convertRect:sublayer.frame toLayer:win.layer];
            if (mapped.size.width >= winW * 0.55 && mapped.size.height >= winH * 0.20) {
                CGFloat mMaxY = CGRectGetMaxY(mapped);
                if (mMaxY > winH * 0.45 && mMaxY < videoMaxY) {
                    videoMaxY = mMaxY;
                }
            }
        }

        if (v != player && LGFIsVideoRenderView(v)) {
            CGFloat vMaxY = CGRectGetMaxY(vrInWin);
            if (vMaxY > winH * 0.45 && vMaxY < videoMaxY) {
                videoMaxY = vMaxY;
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    return videoMaxY;
}

// ============================================================================
// Matte Edge Blur + Compact-on-Scroll TabBar Manager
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
@property (nonatomic, assign) CGFloat lastVideoBottomY;
@property (nonatomic, assign) CGSize lastWinSize;
@property (nonatomic, assign) BOOL lastLayoutApplied;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;
@property (nonatomic, assign) CFTimeInterval lastBgHideTime;

// Compact hotbar on scroll
@property (nonatomic, assign) BOOL isCompactMode;
@property (nonatomic, assign) CGFloat lastFeedOffsetY;
@property (nonatomic, strong) NSTimer *expandTimer;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;
- (void)syncNowForTabBar:(UIView *)tabBar;
- (void)setTabBarCompact:(BOOL)compact tabBar:(UIView *)tabBar animated:(BOOL)animated forceReapply:(BOOL)forceReapply;
- (void)onCompactSettingChanged;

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
        _lastPlayerRect = CGRectZero;
        _lastEdge = 0.0;
        _lastVideoBottomY = 0.0;
        _lastWinSize = CGSizeZero;
        _lastLayoutApplied = NO;
        _isCompactMode = NO;
        _lastFeedOffsetY = 0.0;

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
            }
        }

        if (_blurContainer.layer.filters.count == 0) {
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
            }
        }
        if (!self.portalBottom) {
            UIView *pv = [[gClsUIPortalView alloc] initWithFrame:CGRectZero];
            if (pv) {
                pv.userInteractionEnabled = NO;
                [self configurePortalObject:pv];
                [self.mirrorClip addSubview:pv];
                self.portalBottom = pv;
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
            }
        }
        if (!self.portalBottomLayer) {
            CALayer *pl = [gClsCAPortalLayer layer];
            if (pl) {
                [self configurePortalObject:pl];
                [self.mirrorClip.layer addSublayer:pl];
                self.portalBottomLayer = pl;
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

- (BOOL)isProtectedTabGlassClass:(NSString *)cls {
    return ([cls containsString:@"Glass"] ||
            [cls containsString:@"Pill"] ||
            [cls containsString:@"Selection"] ||
            [cls containsString:@"Button"] ||
            [cls containsString:@"Content"] ||
            [cls containsString:@"GTok"]);
}

- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar {
    if (!tabBar) return;

    [self saveAndClearBackgroundColor:tabBar];

    CGFloat tbW = tabBar.bounds.size.width;
    CGFloat tbH = tabBar.bounds.size.height;

    for (UIView *sub in tabBar.subviews) {
        if ([sub isKindOfClass:[UIVisualEffectView class]]) continue;
        NSString *cls = NSStringFromClass([sub class]);
        if ([self isProtectedTabGlassClass:cls]) continue;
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

        if ([v isKindOfClass:[UIVisualEffectView class]]) {
            for (UIView *child in v.subviews) [stack addObject:child];
            continue;
        }

        NSString *cls = NSStringFromClass([v class]);
        BOOL isProtected = [self isProtectedTabGlassClass:cls];
        BOOL isBgClass = !isProtected && (
            ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound) ||
            (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
            [cls isEqualToString:@"TTKTabBarBlurView"]
        );
        BOOL isHairline = (!isProtected && v.frame.size.height > 0.0 && v.frame.size.height <= 2.5 && v.frame.size.width >= tbW * 0.8);

        if (isBgClass || isHairline) {
            if (!v.hidden) v.hidden = YES;
            [self.hiddenBgViews addObject:v];
        }
        for (UIView *child in v.subviews) {
            [stack addObject:child];
        }
    }

    UIView *parent = tabBar.superview;
    if (parent) {
        for (UIView *sib in parent.subviews) {
            if (sib == tabBar || sib == self.outerHost || [sib isKindOfClass:[UIVisualEffectView class]]) continue;
            NSString *cls = NSStringFromClass([sib class]);
            if ([self isProtectedTabGlassClass:cls]) continue;
            BOOL isBgClass = ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound) ||
                             (gClsTTKTabBarBlurView && [sib isKindOfClass:gClsTTKTabBarBlurView]) ||
                             [cls isEqualToString:@"TTKTabBarBlurView"];
            if (isBgClass) {
                if (!sib.hidden) sib.hidden = YES;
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
    self.lastLayoutApplied = NO;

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

    if (self.isCompactMode && self.cachedTabBar) {
        [self setTabBarCompact:NO tabBar:self.cachedTabBar animated:YES forceReapply:NO];
    }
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
        if (r.size.height <= winH * 0.20 || !CGRectIntersectsRect(r, searchBounds)) continue;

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
        self.cachedTabBar = foundTabBar;
    }
}

// MARK: Compact Hotbar on Scroll

- (BOOL)isBadgeOrIndicatorLabel:(UILabel *)lbl {
    if (lbl.backgroundColor && CGColorGetAlpha(lbl.backgroundColor.CGColor) > 0.1) return YES;
    if (lbl.superview) {
        if (lbl.superview.layer.cornerRadius >= 4.0 && lbl.superview.bounds.size.width < 40.0) return YES;
        NSString *scls = NSStringFromClass([lbl.superview class]);
        if ([scls containsString:@"Badge"] || [scls containsString:@"Notice"] ||
            [scls containsString:@"Unread"] || [scls containsString:@"Bubble"] ||
            [scls containsString:@"Dot"] || [scls containsString:@"Red"]) {
            return YES;
        }
    }
    NSString *cls = NSStringFromClass([lbl class]);
    return ([cls containsString:@"Badge"] || [cls containsString:@"Notice"] ||
            [cls containsString:@"Unread"] || [cls containsString:@"Bubble"] ||
            [cls containsString:@"Dot"] || [cls containsString:@"Red"]);
}

- (BOOL)isInsidePlusButton:(UIView *)view upTo:(UIView *)tabBar {
    UIView *cur = view;
    while (cur && cur != tabBar) {
        NSString *cls = NSStringFromClass([cur class]);
        if ([cls containsString:@"Plus"]) return YES;
        cur = cur.superview;
    }
    return NO;
}

- (void)collectTabBarTitles:(NSMutableArray<UILabel *> *)titles icons:(NSMutableArray<UIImageView *> *)icons inTabBar:(UIView *)tabBar {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:tabBar.subviews];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 120) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if ([v isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)v;
            if (lbl.text.length > 0 && ![self isBadgeOrIndicatorLabel:lbl]) {
                [titles addObject:lbl];
            }
        } else if ([v isKindOfClass:[UIImageView class]]) {
            CGSize sz = v.bounds.size;
            if (sz.width >= 16.0 && sz.width <= 46.0 && sz.height >= 16.0 && sz.height <= 46.0) {
                if (![self isInsidePlusButton:v upTo:tabBar]) {
                    [icons addObject:(UIImageView *)v];
                }
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
}

- (void)setTabBarCompact:(BOOL)compact tabBar:(UIView *)tabBar animated:(BOOL)animated forceReapply:(BOOL)forceReapply {
    if (!tabBar) return;
    if (!forceReapply && self.isCompactMode == compact) return;

    self.isCompactMode = compact;
    BOOL gtokIconsOnly = [[NSUserDefaults standardUserDefaults] boolForKey:@"GTokTabBarIconsOnly"];

    NSMutableArray<UILabel *> *titles = [NSMutableArray array];
    NSMutableArray<UIImageView *> *icons = [NSMutableArray array];
    [self collectTabBarTitles:titles icons:icons inTabBar:tabBar];

    void (^applyBlock)(void) = ^{
        if (compact) {
            CGAffineTransform scale = CGAffineTransformMakeScale(0.88, 0.88);
            CGAffineTransform shift = CGAffineTransformMakeTranslation(0.0, 5.5);
            tabBar.transform = CGAffineTransformConcat(scale, shift);
        } else {
            tabBar.transform = CGAffineTransformIdentity;
        }

        CGFloat targetLabelAlpha = (compact || gtokIconsOnly) ? 0.0 : 1.0;
        for (UILabel *lbl in titles) {
            lbl.alpha = targetLabelAlpha;
        }
        for (UIImageView *icon in icons) {
            icon.transform = compact ? CGAffineTransformMakeTranslation(0.0, 5.5) : CGAffineTransformIdentity;
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.28
                              delay:0.0
             usingSpringWithDamping:0.86
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:applyBlock
                         completion:nil];
    } else {
        applyBlock();
    }
}

- (void)scheduleExpandTabBar {
    [self.expandTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.expandTimer = [NSTimer scheduledTimerWithTimeInterval:2.2 repeats:NO block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.expandTimer = nil;
        if (strongSelf.cachedTabBar) {
            [strongSelf setTabBarCompact:NO tabBar:strongSelf.cachedTabBar animated:YES forceReapply:NO];
        }
    }];
}

- (void)onCompactSettingChanged {
    if (!LGFCompactOnScrollEnabled()) {
        [self.expandTimer invalidate];
        self.expandTimer = nil;
        if (self.cachedTabBar) {
            [self setTabBarCompact:NO tabBar:self.cachedTabBar animated:YES forceReapply:NO];
        }
    }
}

// MARK: Core Sync & Layout

- (void)syncNowForTabBar:(UIView *)tabBar {
    UIWindow *win = tabBar.window ?: LGFKeyWindow();
    if (!win) return;
    self.cachedTabBar = tabBar;

    UIView *player = [self pickActivePlayerInWindow:win];
    if (player && (!self.cachedFeedScrollView || self.cachedFeedScrollView.window != win)) {
        UIScrollView *sv = [self findAncestorScrollViewForPlayer:player inWindow:win];
        if (sv) self.cachedFeedScrollView = sv;
    }

    UIScrollView *feedSV = self.cachedFeedScrollView;
    if (!tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.05 ||
        !feedSV || feedSV.window != win || feedSV.hidden || feedSV.alpha < 0.05) {
        return;
    }

    [self hideTikTokTabBarBackgrounds:tabBar];
    if (player && player.window == win && !player.hidden && player.alpha >= 0.05) {
        self.lastLayoutApplied = NO;
        [self updateLayoutForTabBar:tabBar player:player inWindow:win];
    }
}

- (void)updateLayoutForTabBar:(UIView *)tabBar player:(UIView *)player inWindow:(UIWindow *)win {
    // Compute unscaled tabBar top using center/bounds (unaffected by compact transform)
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGAffineTransform savedTBTransform = tabBar.transform;
    if (!CGAffineTransformIsIdentity(savedTBTransform)) {
        tabBar.transform = CGAffineTransformIdentity;
    }
    CGFloat tabBarTop = CGRectGetMinY([tabBar convertRect:tabBar.bounds toView:win]);
    if (!CGAffineTransformIsIdentity(savedTBTransform)) {
        tabBar.transform = savedTBTransform;
    }

    if (tabBarTop > winH * 0.5 && tabBarTop < winH - 10.0) {
        gSettledEdge = tabBarTop;
    }

    CGFloat edge = gSettledEdge;
    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    if (playerRectInWin.size.height <= winH * 0.20 || edge >= winH - 4.0 || edge <= 100.0) {
        return;
    }

    UIView *host = tabBar.superview;
    if (!host) return;

    CGFloat actualVideoBottom = LGFActualVideoBottomY(player, win);

    if (self.lastLayoutApplied &&
        player == self.lastLaidOutPlayer &&
        CGRectEqualToRect(playerRectInWin, self.lastPlayerRect) &&
        fabs(edge - self.lastEdge) < 0.25 &&
        fabs(actualVideoBottom - self.lastVideoBottomY) < 1.0 &&
        CGSizeEqualToSize(win.bounds.size, self.lastWinSize)) {
        return;
    }

    self.lastLaidOutPlayer = player;
    self.lastPlayerRect = playerRectInWin;
    self.lastEdge = edge;
    self.lastVideoBottomY = actualVideoBottom;
    self.lastWinSize = win.bounds.size;
    self.lastLayoutApplied = YES;

    // If the video itself has a black bar above the dock, do NOT draw a detached blur below it
    if (actualVideoBottom < edge - 5.0 && CGRectGetMaxY(playerRectInWin) < edge + 20.0) {
        if (!self.outerHost.hidden) {
            self.outerHost.hidden = YES;
        }
        return;
    }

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
    CGFloat pMaxY = MIN(py + playerH, actualVideoBottom);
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

    // Center reflection at effective video bottom so reflection axis stays exact even if trimmed
    CGFloat effectiveH = MAX(1.0, pMaxY - py);
    CGFloat mirrorCenterY = effectiveH - playerH * 0.5 - 2.0;
    if (self.portalBottom) {
        self.portalBottom.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottom.center = CGPointMake(playerMidX, mirrorCenterY);
        self.portalBottom.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (self.portalBottomLayer) {
        self.portalBottomLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottomLayer.position = CGPointMake(playerMidX, mirrorCenterY);
        self.portalBottomLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    [CATransaction commit];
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
            self.lastFeedOffsetY = sv.contentOffset.y;
        }
    }

    UIScrollView *feedSV = self.cachedFeedScrollView;

    // Only restore backgrounds when genuinely leaving the feed tab (not when Comments sheet shrinks player)
    if (!feedSV || feedSV.window != win || feedSV.hidden || feedSV.alpha < 0.05 ||
        !tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.05) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    // Handle Instagram-style compact hotbar on feed scroll
    if (LGFCompactOnScrollEnabled()) {
        CGFloat offY = feedSV.contentOffset.y;
        if (feedSV.isDragging || feedSV.isDecelerating || fabs(offY - self.lastFeedOffsetY) > 2.0) {
            self.lastFeedOffsetY = offY;
            [self setTabBarCompact:YES tabBar:tabBar animated:YES forceReapply:NO];
            [self scheduleExpandTabBar];
        }
    } else if (self.isCompactMode) {
        [self setTabBarCompact:NO tabBar:tabBar animated:YES forceReapply:NO];
    }

    if (tabBar != self.lastHiddenTabBar || (now - self.lastBgHideTime >= 1.0)) {
        self.lastHiddenTabBar = tabBar;
        self.lastBgHideTime = now;
        [self hideTikTokTabBarBackgrounds:tabBar];
    }

    if (!player || player.window != win || player.hidden || player.alpha < 0.05) {
        return;
    }

    [self updateLayoutForTabBar:tabBar player:player inWindow:win];
}

@end

// ============================================================================
// GTok Glass Enforcement & GTok Settings Toggle UI
// ============================================================================

static void LGFEnforceGTokGlassStyle(UIView *tabBar) {
    if (!tabBar || gApplyingGTokStyle) return;
    gApplyingGTokStyle = YES;

    LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
    BOOL wasCompact = mgr.isCompactMode;
    if (wasCompact) {
        tabBar.transform = CGAffineTransformIdentity;
    }

    if (gGTokOrganizerLayout) {
        gGTokOrganizerLayout(tabBar);
    }
    if (gGTokGlassApply) {
        gGTokGlassApply(tabBar);
    }

    if (wasCompact) {
        [mgr setTabBarCompact:YES tabBar:tabBar animated:NO forceReapply:YES];
    }

    gApplyingGTokStyle = NO;
}

@interface LGFSettingsSwitchHandler : NSObject
+ (instancetype)shared;
- (void)onCompactSwitchChanged:(UISwitch *)sender;
@end

@implementation LGFSettingsSwitchHandler

+ (instancetype)shared {
    static LGFSettingsSwitchHandler *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [LGFSettingsSwitchHandler new];
    });
    return inst;
}

- (void)onCompactSwitchChanged:(UISwitch *)sender {
    BOOL on = sender.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kLGFCompactOnScrollKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    for (UISwitch *sw in gSettingsSwitches.allObjects) {
        if (sw != sender && sw.isOn != on) {
            [sw setOn:on animated:YES];
        }
    }
    [[LGFEdgeBlurManager shared] onCompactSettingChanged];
}

@end

static UITableView *LGFFindTableViewInVC(UIViewController *vc) {
    if (!vc) return nil;
    if ([vc isKindOfClass:[UITableViewController class]]) {
        return ((UITableViewController *)vc).tableView;
    }
    if (!vc.isViewLoaded || !vc.view) return nil;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:vc.view];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 60) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;
        if ([v isKindOfClass:[UITableView class]]) {
            return (UITableView *)v;
        }
        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
    return nil;
}

static void LGFAttachCompactToggleToVC(UIViewController *vc) {
    UITableView *tv = LGFFindTableViewInVC(vc);
    if (!tv) return;

    CGFloat tvW = MAX(tv.bounds.size.width, 320.0);
    UIView *existingContainer = objc_getAssociatedObject(tv, kLGFSettingsCardAttachedKey);
    if (existingContainer) {
        if (fabs(existingContainer.frame.size.width - tvW) > 1.0) {
            CGRect f = existingContainer.frame;
            f.size.width = tvW;
            existingContainer.frame = f;
        }
        if (tv.tableFooterView != existingContainer) {
            tv.tableFooterView = existingContainer;
        }
        return;
    }

    UIView *origFooter = tv.tableFooterView;
    CGFloat origH = (origFooter && origFooter != existingContainer) ? origFooter.frame.size.height : 0.0;
    CGFloat cardHeight = 76.0;
    CGFloat topMargin = (origH > 0.0) ? 10.0 : 8.0;
    CGFloat bottomMargin = 24.0;
    CGFloat totalHeight = origH + topMargin + cardHeight + bottomMargin;

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, tvW, totalHeight)];
    container.backgroundColor = [UIColor clearColor];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    if (origFooter && origH > 0.0) {
        tv.tableFooterView = nil;
        origFooter.frame = CGRectMake(0.0, 0.0, tvW, origH);
        origFooter.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [container addSubview:origFooter];
    }

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, origH + topMargin, tvW - 32.0, cardHeight)];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 14.0;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [container addSubview:card];

    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
    [sw sizeToFit];
    CGSize swSize = sw.bounds.size;
    sw.frame = CGRectMake(card.bounds.size.width - swSize.width - 14.0,
                          (cardHeight - swSize.height) * 0.5,
                          swSize.width,
                          swSize.height);
    sw.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    sw.onTintColor = [UIColor colorWithRed:254.0/255.0 green:44.0/255.0 blue:85.0/255.0 alpha:1.0];
    sw.on = LGFCompactOnScrollEnabled();
    [sw addTarget:[LGFSettingsSwitchHandler shared]
           action:@selector(onCompactSwitchChanged:)
 forControlEvents:UIControlEventValueChanged];
    [gSettingsSwitches addObject:sw];
    [card addSubview:sw];

    CGFloat textMaxW = MAX(120.0, card.bounds.size.width - swSize.width - 40.0);

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 12.0, textMaxW, 20.0)];
    titleLbl.text = @"Компактный хотбар при листании";
    titleLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    titleLbl.textColor = [UIColor labelColor];
    titleLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [card addSubview:titleLbl];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 34.0, textMaxW, 32.0)];
    subLbl.text = @"Уменьшать панель и скрывать подписи при свайпе видео (как в Instagram)";
    subLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    subLbl.textColor = [UIColor secondaryLabelColor];
    subLbl.numberOfLines = 2;
    subLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [card addSubview:subLbl];

    objc_setAssociatedObject(tv, kLGFSettingsCardAttachedKey, container, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    tv.tableFooterView = container;
}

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
// Targeted Objective-C Class Hooking Helpers (Zero Global UIView Swizzling!)
// ============================================================================

static Method LGFFindOwnMethod(Class cls, SEL sel) {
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
    return ownMethod;
}

static void LGFHookVoidMethod(Class cls, SEL sel, void (^postHook)(id selfObj)) {
    if (!cls || !sel || !postHook) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj) {
            if (origIMP) {
                ((void (*)(id, SEL))origIMP)(selfObj, sel);
            }
            copiedHook(selfObj);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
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
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolMethod(Class cls, SEL sel, void (^postHook)(id selfObj, BOOL arg)) {
    if (!cls || !sel || !postHook) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, BOOL) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, BOOL arg) {
            if (origIMP) {
                ((void (*)(id, SEL, BOOL))origIMP)(selfObj, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "v@:B";
        id block = ^(__unsafe_unretained id selfObj, BOOL arg) {
            if (superCls) {
                struct objc_super sup = { selfObj, superCls };
                ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookDoubleMethod(Class cls, SEL sel, void (^postHook)(id selfObj, CGFloat arg)) {
    if (!cls || !sel || !postHook) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, CGFloat) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, CGFloat arg) {
            if (origIMP) {
                ((void (*)(id, SEL, CGFloat))origIMP)(selfObj, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "v@:d";
        id block = ^(__unsafe_unretained id selfObj, CGFloat arg) {
            if (superCls) {
                struct objc_super sup = { selfObj, superCls };
                ((void (*)(struct objc_super *, SEL, CGFloat))objc_msgSendSuper)(&sup, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookIntMethod(Class cls, SEL sel, void (^postHook)(id selfObj, NSInteger arg)) {
    if (!cls || !sel || !postHook) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, NSInteger) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, NSInteger arg) {
            if (origIMP) {
                ((void (*)(id, SEL, NSInteger))origIMP)(selfObj, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "v@:q";
        id block = ^(__unsafe_unretained id selfObj, NSInteger arg) {
            if (superCls) {
                struct objc_super sup = { selfObj, superCls };
                ((void (*)(struct objc_super *, SEL, NSInteger))objc_msgSendSuper)(&sup, sel, arg);
            }
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

// ============================================================================
// UIWindow sendEvent: (Scrubber Touch + TabBar Tap Expand)
// ============================================================================

static void (*orig_UIWindow_sendEvent)(id, SEL, UIEvent *) = NULL;

static void lgf_UIWindow_sendEvent(UIWindow *self, SEL _cmd, UIEvent *event) {
    if (orig_UIWindow_sendEvent) {
        orig_UIWindow_sendEvent(self, _cmd, event);
    }

    if (!event || event.type != UIEventTypeTouches) return;

    NSSet<UITouch *> *touches = [event touchesForWindow:self];
    if (touches.count == 0) return;

    LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
    UIView *tabBar = mgr.cachedTabBar;
    BOOL hasBars = (gTrackedProgressBars.count > 0);

    if (!hasBars && (!mgr.isCompactMode || !tabBar)) return;

    BOOL touchEndedOrCancelled = NO;

    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan: {
                CGPoint pt = [touch locationInView:self];

                if (mgr.isCompactMode && tabBar && tabBar.window == self && !tabBar.hidden) {
                    CGRect tbRect = [tabBar convertRect:tabBar.bounds toView:self];
                    if (CGRectContainsPoint(CGRectInset(tbRect, -8.0, -8.0), pt)) {
                        [mgr setTabBarCompact:NO tabBar:tabBar animated:YES forceReapply:NO];
                    }
                }

                if (!hasBars) break;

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
                if (!hasBars) break;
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
                if (!hasBars) break;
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
// Entry Point
// ============================================================================

__attribute__((constructor))
static void LGFInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LGFInitCachedClasses();
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"GTokForceProgressBar"];

        // 1. TTKTabBar hooks: keep GTok Liquid Glass applied & blur synced without flicker
        Class tabCls = gClsTTKTabBar ?: [UITabBar class];
        LGFHookVoidMethod(tabCls, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [[LGFEdgeBlurManager shared] noteTabBarSeen:v];
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookVoidMethod(tabCls, @selector(layoutSubviews), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookIntMethod(tabCls, NSSelectorFromString(@"updateLiquidGlassChromeWithInterfaceStyle:"), ^(id selfObj, NSInteger style) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookBoolMethod(tabCls, @selector(setHidden:), ^(id selfObj, BOOL hidden) {
            UIView *v = (UIView *)selfObj;
            if (!hidden && v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookDoubleMethod(tabCls, @selector(setAlpha:), ^(id selfObj, CGFloat alpha) {
            UIView *v = (UIView *)selfObj;
            if (alpha > 0.05 && v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        // 2. Player hooks
        LGFHookVoidMethod(gClsTTKFeedPlayerContainer, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
            }
        });

        LGFHookVoidMethod(gClsAWEVideoPlayerView, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
            }
        });

        // 3. Progress bar hooks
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

        // 4. GTok Settings UI hooks for Compact Hotbar toggle
        NSArray *settingsClasses = @[
            gClsGTokSettingsVC ?: [NSNull null],
            gClsGTokTabBarGlassVC ?: [NSNull null],
            gClsGTokTabBarOrganizerVC ?: [NSNull null]
        ];
        for (id entry in settingsClasses) {
            if (entry == [NSNull null]) continue;
            Class vcCls = (Class)entry;
            LGFHookBoolMethod(vcCls, @selector(viewDidAppear:), ^(id selfObj, BOOL animated) {
                LGFAttachCompactToggleToVC((UIViewController *)selfObj);
            });
            LGFHookVoidMethod(vcCls, @selector(viewDidLayoutSubviews), ^(id selfObj) {
                LGFAttachCompactToggleToVC((UIViewController *)selfObj);
            });
        }

        // 5. Window touch & native scrub notifications
        LGFSwizzle([UIWindow class], @selector(sendEvent:), (IMP)lgf_UIWindow_sendEvent, (IMP *)&orig_UIWindow_sendEvent);
        [[LGFNotificationListener shared] registerObservers];
        [[LGFEdgeBlurManager shared] start];
    });
}
