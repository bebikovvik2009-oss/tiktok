#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ============================================================================
// LiquidGlassEdgeFix v2
// 1. Live mirrored + blurred ambient extension behind TikTok's bottom
//    Liquid Glass tab bar (via _UIPortalView / CAPortalLayer + CAFilter).
// 2. Hides AWEFeedPlayerBottomProgressBar via CALayer mask when idle (keeping
//    hit-testing intact) and reveals it with a smooth fade only while scrubbing.
// 3. Displays a 6-second diagnostic banner 8s after launch to verify runtime hooks.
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
static Class gClsTTKTabBarBlurView = Nil;
static Class gClsUIPortalView = Nil;
static Class gClsCAPortalLayer = Nil;
static Class gClsCAFilter = Nil;

// Scrubbing state
static BOOL gIsScrubbing = NO;
static NSTimer *gHideScrubberTimer = nil;
static NSHashTable<UIView *> *gTrackedProgressBars = nil;
static NSHashTable<UITouch *> *gActiveScrubTouches = nil;

static const void *kOrigMaskKey = &kOrigMaskKey;
static const void *kEmptyMaskKey = &kEmptyMaskKey;
static const void *kOrigBgColorKey = &kOrigBgColorKey;

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);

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
        gClsTTKTabBarBlurView = NSClassFromString(@"TTKTabBarBlurView");
        gClsUIPortalView = NSClassFromString(@"_UIPortalView");
        gClsCAPortalLayer = NSClassFromString(@"CAPortalLayer");
        gClsCAFilter = NSClassFromString(@"CAFilter");

        gTrackedProgressBars = [NSHashTable weakObjectsHashTable];
        gActiveScrubTouches = [NSHashTable weakObjectsHashTable];
    });
}

// ============================================================================
// Progress Bar Masking & Scrub Detection
// ============================================================================

static void LGFTrackProgressBar(UIView *bar) {
    if (!bar) return;
    gFoundProgress = YES;
    [gTrackedProgressBars addObject:bar];
    LGFApplyMaskToProgressBar(bar, !gIsScrubbing, NO);
}

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated) {
    if (!bar) return;

    // Ensure UIKit keeps hit-testing enabled on the slider at all times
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
            // Save original mask (use NSNull when nil so we know we already saved it)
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
    gHideScrubberTimer = [NSTimer scheduledTimerWithTimeInterval:0.45 repeats:NO block:^(NSTimer * _Nonnull timer) {
        gHideScrubberTimer = nil;
        if (gActiveScrubTouches.count > 0) return;
        LGFSetScrubbing(NO);
    }];
}

// ============================================================================
// Ambient Mirrored Edge Blur Manager (Instagram Reels Style)
// ============================================================================

@interface LGFEdgeBlurManager : NSObject

@property (nonatomic, strong) UIView *mirrorHost;
@property (nonatomic, strong) UIView *portalView;
@property (nonatomic, strong) CALayer *portalLayer;
@property (nonatomic, strong) UIVisualEffectView *fallbackBlurView;
@property (nonatomic, strong) UIView *scrimView;
@property (nonatomic, strong) CAGradientLayer *scrimLayer;
@property (nonatomic, strong) UIVisualEffectView *featherView;
@property (nonatomic, strong) CAGradientLayer *featherMask;
@property (nonatomic, strong) CADisplayLink *displayLink;

@property (nonatomic, weak) UIView *cachedTabBar;
@property (nonatomic, weak) UIView *cachedPlayer;
@property (nonatomic, weak) UIView *currentPortalSource;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;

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

        _mirrorHost = [[UIView alloc] initWithFrame:CGRectZero];
        _mirrorHost.clipsToBounds = YES;
        _mirrorHost.userInteractionEnabled = NO;
        _mirrorHost.backgroundColor = [UIColor clearColor];
        _mirrorHost.hidden = YES;

        // Try private CAFilter Gaussian blur on mirrorHost.layer
        if (gClsCAFilter && [gClsCAFilter respondsToSelector:NSSelectorFromString(@"filterWithType:")]) {
            SEL sel = NSSelectorFromString(@"filterWithType:");
            id filter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(gClsCAFilter, sel, @"gaussianBlur");
            if (filter) {
                [filter setValue:@28 forKey:@"inputRadius"];
                [filter setValue:@YES forKey:@"inputNormalizeEdges"];
                _mirrorHost.layer.filters = @[filter];
                gUsedBlurFilter = YES;
            }
        }

        // Fallback blur if CAFilter unavailable
        if (!gUsedBlurFilter) {
            UIBlurEffect *fx = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            _fallbackBlurView = [[UIVisualEffectView alloc] initWithEffect:fx];
            _fallbackBlurView.userInteractionEnabled = NO;
            [_mirrorHost addSubview:_fallbackBlurView];
        }

        // Scrim above mirror (still below tabBar) for icon legibility
        _scrimView = [[UIView alloc] initWithFrame:CGRectZero];
        _scrimView.userInteractionEnabled = NO;
        _scrimView.hidden = YES;
        _scrimLayer = [CAGradientLayer layer];
        _scrimLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.30].CGColor
        ];
        _scrimLayer.startPoint = CGPointMake(0.5, 0.0);
        _scrimLayer.endPoint = CGPointMake(0.5, 1.0);
        [_scrimView.layer addSublayer:_scrimLayer];

        // Feather blur strip straddling the bottom edge of the video
        UIBlurEffect *featherBlur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        _featherView = [[UIVisualEffectView alloc] initWithEffect:featherBlur];
        _featherView.userInteractionEnabled = NO;
        _featherView.hidden = YES;
        _featherMask = [CAGradientLayer layer];
        _featherMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor
        ];
        _featherMask.locations = @[@0.0, @0.6, @1.0];
        _featherMask.startPoint = CGPointMake(0.5, 0.0);
        _featherMask.endPoint = CGPointMake(0.5, 1.0);
        _featherView.layer.mask = _featherMask;
    }
    return self;
}

- (void)start {
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(20, 30, 30);
    } else {
        _displayLink.preferredFramesPerSecond = 30;
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)noteTabBarSeen:(UIView *)tabBar {
    if (!tabBar) return;
    gFoundTabBar = YES;
    self.cachedTabBar = tabBar;
}

- (void)ensurePortalForPlayer:(UIView *)player {
    if (!player) return;

    if (gClsUIPortalView) {
        if (!self.portalView) {
            UIView *pv = [[gClsUIPortalView alloc] initWithFrame:CGRectZero];
            if (pv) {
                pv.userInteractionEnabled = NO;
                [self configurePortalObject:pv];
                if (self.fallbackBlurView) {
                    [self.mirrorHost insertSubview:pv belowSubview:self.fallbackBlurView];
                } else {
                    [self.mirrorHost addSubview:pv];
                }
                self.portalView = pv;
                gUsedPortal = YES;
            }
        }
        if (self.portalView && self.currentPortalSource != player) {
            SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
            if ([self.portalView respondsToSelector:setSrcSel]) {
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalView, setSrcSel, player);
            }
            self.currentPortalSource = player;
        }
    } else if (gClsCAPortalLayer) {
        if (!self.portalLayer) {
            CALayer *pl = [gClsCAPortalLayer layer];
            if (pl) {
                [self configurePortalObject:pl];
                [self.mirrorHost.layer insertSublayer:pl atIndex:0];
                self.portalLayer = pl;
                gUsedPortal = YES;
            }
        }
        if (self.portalLayer && self.currentPortalSource != player) {
            @try {
                [self.portalLayer setValue:player.layer forKey:@"sourceLayer"];
            } @catch (__unused NSException *e) {}
            self.currentPortalSource = player;
        }
    }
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

- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar {
    if (!tabBar) return;

    // Clear tabBar's own backgroundColor if opaque/dark
    [self saveAndClearBackgroundColor:tabBar];

    // Direct plain near-black full-width children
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

    // Descendants matching TabBarBackgroundView or TTKTabBarBlurView
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:tabBar.subviews];
    NSInteger guard = 0;
    while (stack.count > 0 && guard < 120) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        guard++;
        NSString *cls = NSStringFromClass([v class]);
        BOOL isBgClass = ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound) ||
                         (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
                         [cls isEqualToString:@"TTKTabBarBlurView"];
        if (isBgClass) {
            if (!v.hidden) {
                v.hidden = YES;
            }
            [self.hiddenBgViews addObject:v];
        }
        for (UIView *child in v.subviews) {
            [stack addObject:child];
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
    if (!self.mirrorHost.hidden) self.mirrorHost.hidden = YES;
    if (!self.scrimView.hidden) self.scrimView.hidden = YES;
    if (!self.featherView.hidden) self.featherView.hidden = YES;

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

- (void)searchViewTreeInWindow:(UIWindow *)win {
    if (!win) return;
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGPoint centerPt = CGPointMake(winW * 0.5, winH * 0.5);

    UIView *foundTabBar = nil;
    UIView *foundFeedContainer = nil;
    UIView *foundFallbackPlayer = nil;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:win];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 650) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (v == self.mirrorHost || v == self.scrimView || v == self.featherView) continue;

        // Track progress bars even if hidden/alpha 0 so we don't miss them
        if (gClsProgressBar && [v isKindOfClass:gClsProgressBar]) {
            LGFTrackProgressBar(v);
        }

        if (v.hidden || v.alpha < 0.05) continue;

        if (!foundTabBar) {
            if ((gClsTTKTabBar && [v isKindOfClass:gClsTTKTabBar]) ||
                [v isKindOfClass:[UITabBar class]]) {
                foundTabBar = v;
            }
        }

        if (gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) {
            CGRect r = [v convertRect:v.bounds toView:win];
            if (r.size.height > winH * 0.5 && CGRectContainsPoint(r, centerPt)) {
                foundFeedContainer = v;
            }
        } else if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) {
            CGRect r = [v convertRect:v.bounds toView:win];
            if (r.size.height > winH * 0.5 && CGRectContainsPoint(r, centerPt)) {
                foundFallbackPlayer = v;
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

    UIView *bestPlayer = nil;
    if (foundFeedContainer) {
        CGRect r = [foundFeedContainer convertRect:foundFeedContainer.bounds toView:win];
        if (CGRectGetMaxY(r) < winH - 4.0) {
            bestPlayer = foundFeedContainer;
        }
    }
    if (!bestPlayer) {
        bestPlayer = foundFallbackPlayer ?: foundFeedContainer;
    }
    if (bestPlayer) {
        gFoundPlayer = YES;
    }
    self.cachedPlayer = bestPlayer;
}

- (void)tick {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;

    UIWindow *win = LGFKeyWindow();
    if (!win) return;

    CFTimeInterval now = CACurrentMediaTime();
    BOOL needsSearch = (now - self.lastTreeSearchTime >= 0.30) ||
                       !self.cachedTabBar || !self.cachedTabBar.window ||
                       !self.cachedPlayer || !self.cachedPlayer.window;
    if (needsSearch) {
        self.lastTreeSearchTime = now;
        [self searchViewTreeInWindow:win];
    }

    UIView *tabBar = self.cachedTabBar;
    UIView *player = self.cachedPlayer;

    if (!tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.05 ||
        !player || player.window != win || player.hidden || player.alpha < 0.05) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGFloat edge = CGRectGetMaxY(playerRectInWin);

    if (playerRectInWin.size.height <= winH * 0.5 || edge >= winH - 4.0 || edge <= 100.0) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    UIView *host = tabBar.superview;
    if (!host) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    // Active feed with gap below video: replace black bar background with mirrored ambient blur
    [self hideTikTokTabBarBackgrounds:tabBar];
    [self ensurePortalForPlayer:player];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // Insert mirrorHost -> featherView -> scrimView strictly below tabBar
    if (self.mirrorHost.superview != host) {
        [host insertSubview:self.mirrorHost belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.mirrorHost] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.mirrorHost belowSubview:tabBar];
    }

    if (self.featherView.superview != host) {
        [host insertSubview:self.featherView belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.featherView] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.featherView belowSubview:tabBar];
    }

    if (self.scrimView.superview != host) {
        [host insertSubview:self.scrimView belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.scrimView] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.scrimView belowSubview:tabBar];
    }

    CGRect mirrorWinRect = CGRectMake(0.0, edge, winW, winH - edge);
    CGRect mirrorHostRect = [win convertRect:mirrorWinRect toView:host];
    self.mirrorHost.frame = mirrorHostRect;
    self.mirrorHost.hidden = NO;

    if (self.fallbackBlurView) {
        self.fallbackBlurView.frame = self.mirrorHost.bounds;
    }

    // Position flipped live mirror so video's bottom edge touches y=0 of mirrorHost
    CGFloat playerW = playerRectInWin.size.width;
    CGFloat playerH = playerRectInWin.size.height;
    if (self.portalView) {
        self.portalView.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalView.center = CGPointMake(playerW * 0.5, playerH * 0.5);
        self.portalView.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (self.portalLayer) {
        self.portalLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalLayer.position = CGPointMake(playerW * 0.5, playerH * 0.5);
        self.portalLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    self.scrimView.frame = mirrorHostRect;
    self.scrimLayer.frame = self.scrimView.bounds;
    self.scrimView.hidden = NO;

    CGRect featherWinRect = CGRectMake(0.0, edge - 28.0, winW, 40.0);
    CGRect featherHostRect = [win convertRect:featherWinRect toView:host];
    self.featherView.frame = featherHostRect;
    self.featherMask.frame = self.featherView.bounds;
    self.featherView.hidden = NO;

    [CATransaction commit];
}

@end

// ============================================================================
// Objective-C Method Swizzling (UIView layoutSubviews & UIWindow sendEvent:)
// ============================================================================

static void (*orig_UIView_layoutSubviews)(id, SEL) = NULL;
static void (*orig_UIWindow_sendEvent)(id, SEL, UIEvent *) = NULL;

static void lgf_UIView_layoutSubviews(UIView *self, SEL _cmd) {
    if (orig_UIView_layoutSubviews) {
        orig_UIView_layoutSubviews(self, _cmd);
    }

    if (gClsTTKTabBar && [self isKindOfClass:gClsTTKTabBar]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:self];
    } else if (!gClsTTKTabBar && [self isKindOfClass:[UITabBar class]]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:self];
    } else if (gClsProgressBar && [self isKindOfClass:gClsProgressBar]) {
        LGFTrackProgressBar(self);
    }
}

static void lgf_UIWindow_sendEvent(UIWindow *self, SEL _cmd, UIEvent *event) {
    if (orig_UIWindow_sendEvent) {
        orig_UIWindow_sendEvent(self, _cmd, event);
    }

    if (!event || event.type != UIEventTypeTouches) return;

    NSSet<UITouch *> *touches = [event touchesForWindow:self];
    if (touches.count == 0) return;

    NSArray<UIView *> *bars = gTrackedProgressBars.allObjects;
    BOOL touchEndedOrCancelled = NO;

    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan: {
                CGPoint pt = [touch locationInView:self];
                for (UIView *bar in bars) {
                    if (bar.window != self || bar.hidden || bar.alpha < 0.01) continue;
                    CGRect barRect = [bar convertRect:bar.bounds toView:self];
                    CGRect expanded = CGRectInset(barRect, 0.0, -22.0);
                    if (CGRectContainsPoint(expanded, pt)) {
                        [gActiveScrubTouches addObject:touch];
                        LGFSetScrubbing(YES);
                        break;
                    }
                }
                break;
            }
            case UITouchPhaseMoved:
            case UITouchPhaseStationary: {
                if ([gActiveScrubTouches containsObject:touch]) {
                    LGFSetScrubbing(YES);
                }
                break;
            }
            case UITouchPhaseEnded:
            case UITouchPhaseCancelled: {
                if ([gActiveScrubTouches containsObject:touch]) {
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
// Diagnostic Banner (shown 8s after launch for 6s)
// ============================================================================

static void LGFShowDiagnosticBanner(void) {
    NSString *status = [NSString stringWithFormat:
        @"LGF v2 | tabBar %@ | player %@ | progress %@ | portal %@ | blurFilter %@",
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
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
        LGFSwizzle([UIWindow class], @selector(sendEvent:), (IMP)lgf_UIWindow_sendEvent, (IMP *)&orig_UIWindow_sendEvent);

        [[LGFEdgeBlurManager shared] start];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGFShowDiagnosticBanner();
        });
    });
}
