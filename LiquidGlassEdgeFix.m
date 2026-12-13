#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

// ============================================================================
// LiquidGlassEdgeFix v3
// 1. Continuous single-pass Instagram-style ambient blur behind TikTok's
//    Liquid Glass bottom bar (top video strip + mirrored bottom strip under
//    one Gaussian blur, masked smoothly at the outer host -> zero hard seam,
//    zero dark feather bar).
// 2. 60fps scroll-synced player tracking + hysteresis -> zero black flashes
//    when swiping between videos.
// 3. Frame-0 progress bar masking + TikTok native scrub notifications +
//    touch-direction scrub detection -> reliable first-try scrubbing.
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

// Shared edge state
static CGFloat gSettledEdge = 0.0;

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

        gTrackedProgressBars = [NSHashTable weakObjectsHashTable];
        gCandidateScrubTouches = [NSHashTable weakObjectsHashTable];
        gActiveScrubTouches = [NSHashTable weakObjectsHashTable];
    });
}

// ============================================================================
// Progress Bar Tracking, Masking & Scrub Detection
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

static void LGFTrackProgressBar(UIView *bar) {
    if (!bar) return;
    gFoundProgress = YES;
    [gTrackedProgressBars addObject:bar];
    LGFApplyMaskToProgressBar(bar, !gIsScrubbing, NO);
}

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated) {
    if (!bar) return;

    // Keep hit-testing active even while visually hidden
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
// Continuous Single-Pass Instagram-Style Edge Blur Manager
// ============================================================================

@interface LGFEdgeBlurManager : NSObject

@property (nonatomic, strong) UIView *outerHost;
@property (nonatomic, strong) CAGradientLayer *outerMask;
@property (nonatomic, strong) UIView *blurContainer;
@property (nonatomic, strong) UIView *topClip;
@property (nonatomic, strong) UIView *bottomClip;
@property (nonatomic, strong) UIView *portalTop;
@property (nonatomic, strong) UIView *portalBottom;
@property (nonatomic, strong) CALayer *portalTopLayer;
@property (nonatomic, strong) CALayer *portalBottomLayer;
@property (nonatomic, strong) UIVisualEffectView *fallbackBlurView;
@property (nonatomic, strong) UIView *scrimView;
@property (nonatomic, strong) CAGradientLayer *scrimLayer;
@property (nonatomic, strong) CADisplayLink *displayLink;

@property (nonatomic, weak) UIView *cachedTabBar;
@property (nonatomic, weak) UIScrollView *cachedFeedScrollView;
@property (nonatomic, weak) UIView *cachedPlayer;
@property (nonatomic, weak) UIView *currentPortalSource;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;
@property (nonatomic, assign) NSInteger consecutivePlayerMisses;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;
- (void)fastScanFeedScrollView:(UIWindow *)win;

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

        // Outer host carries the alpha fade mask (prevents black edge bleeding from inner blur filter)
        _outerHost = [[UIView alloc] initWithFrame:CGRectZero];
        _outerHost.clipsToBounds = YES;
        _outerHost.userInteractionEnabled = NO;
        _outerHost.backgroundColor = [UIColor clearColor];
        _outerHost.hidden = YES;

        _outerMask = [CAGradientLayer layer];
        _outerMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.08].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.38].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.82].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor
        ];
        _outerMask.startPoint = CGPointMake(0.5, 0.0);
        _outerMask.endPoint = CGPointMake(0.5, 1.0);
        _outerHost.layer.mask = _outerMask;

        // Inner blur container holds both top (right-side-up) and bottom (mirrored) portals
        _blurContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _blurContainer.clipsToBounds = NO;
        _blurContainer.userInteractionEnabled = NO;
        _blurContainer.backgroundColor = [UIColor clearColor];
        [_outerHost addSubview:_blurContainer];

        _topClip = [[UIView alloc] initWithFrame:CGRectZero];
        _topClip.clipsToBounds = YES;
        _topClip.userInteractionEnabled = NO;
        _topClip.backgroundColor = [UIColor clearColor];
        [_blurContainer addSubview:_topClip];

        _bottomClip = [[UIView alloc] initWithFrame:CGRectZero];
        _bottomClip.clipsToBounds = YES;
        _bottomClip.userInteractionEnabled = NO;
        _bottomClip.backgroundColor = [UIColor clearColor];
        [_blurContainer addSubview:_bottomClip];

        // Single-pass CAFilter Gaussian blur across the seam
        if (gClsCAFilter && [gClsCAFilter respondsToSelector:NSSelectorFromString(@"filterWithType:")]) {
            SEL sel = NSSelectorFromString(@"filterWithType:");
            id filter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(gClsCAFilter, sel, @"gaussianBlur");
            if (filter) {
                [filter setValue:@32 forKey:@"inputRadius"];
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

        // Subtle scrim above outerHost (below tabBar) only below the video edge
        _scrimView = [[UIView alloc] initWithFrame:CGRectZero];
        _scrimView.userInteractionEnabled = NO;
        _scrimView.hidden = YES;
        _scrimLayer = [CAGradientLayer layer];
        _scrimLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.26].CGColor
        ];
        _scrimLayer.startPoint = CGPointMake(0.5, 0.0);
        _scrimLayer.endPoint = CGPointMake(0.5, 1.0);
        [_scrimView.layer addSublayer:_scrimLayer];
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
                [self.topClip addSubview:pv];
                self.portalTop = pv;
                gUsedPortal = YES;
            }
        }
        if (!self.portalBottom) {
            UIView *pv = [[gClsUIPortalView alloc] initWithFrame:CGRectZero];
            if (pv) {
                pv.userInteractionEnabled = NO;
                [self configurePortalObject:pv];
                [self.bottomClip addSubview:pv];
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
                [self.topClip.layer addSublayer:pl];
                self.portalTopLayer = pl;
                gUsedPortal = YES;
            }
        }
        if (!self.portalBottomLayer) {
            CALayer *pl = [gClsCAPortalLayer layer];
            if (pl) {
                [self configurePortalObject:pl];
                [self.bottomClip.layer addSublayer:pl];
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

    // Direct plain near-black full-width children
    for (UIView *sub in tabBar.subviews) {
        if ([sub isKindOfClass:[UIVisualEffectView class]]) continue;
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"Glass"] || [cls containsString:@"Button"] || [cls containsString:@"Content"]) continue;
        if (sub.frame.size.width >= tbW * 0.85 && sub.frame.size.height >= tbH * 0.55) {
            [self saveAndClearBackgroundColor:sub];
        }
    }

    // Descendants inside tabBar: TabBarBackgroundView, TTKTabBarBlurView, or 1-2pt hairline separators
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

    // Also check direct siblings of tabBar in tabBar.superview
    UIView *parent = tabBar.superview;
    if (parent) {
        for (UIView *sib in parent.subviews) {
            if (sib == tabBar || sib == self.outerHost || sib == self.scrimView) continue;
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
    if (!self.scrimView.hidden) self.scrimView.hidden = YES;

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

- (UIView *)pickBestPlayerFromCandidates:(NSArray<UIView *> *)candidates inWindow:(UIWindow *)win probeEdge:(CGFloat)probeEdge {
    if (candidates.count == 0) return nil;
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGFloat probeY = (probeEdge > 100.0) ? (probeEdge - 8.0) : (winH * 0.5);
    CGPoint probePt = CGPointMake(winW * 0.5, probeY);

    UIView *coveringProbe = nil;
    UIView *closestToEdge = nil;
    CGFloat bestDist = CGFLOAT_MAX;

    for (UIView *v in candidates) {
        CGRect r = [v convertRect:v.bounds toView:win];
        if (r.size.height <= winH * 0.5 || !CGRectIntersectsRect(r, win.bounds)) continue;

        if (CGRectContainsPoint(r, probePt)) {
            if (!coveringProbe || CGRectGetMaxY(r) < winH - 4.0) {
                coveringProbe = v;
            }
        }
        CGFloat dist = fabs(CGRectGetMaxY(r) - probeEdge);
        if (dist < bestDist) {
            bestDist = dist;
            closestToEdge = v;
        }
    }
    return coveringProbe ?: closestToEdge;
}

- (void)fastScanFeedScrollView:(UIWindow *)win {
    UIScrollView *sv = self.cachedFeedScrollView;
    if (!sv || sv.window != win || sv.hidden || sv.alpha < 0.05) return;

    CGFloat winH = win.bounds.size.height;
    CGFloat probeEdge = gSettledEdge > 100.0 ? gSettledEdge : (winH - 84.0);

    NSMutableArray<UIView *> *containerCandidates = [NSMutableArray array];
    NSMutableArray<UIView *> *fallbackCandidates = [NSMutableArray array];

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:sv];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 180) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (LGFIsFeedProgressBar(v, win)) {
            LGFTrackProgressBar(v);
        }

        if (v.hidden || v.alpha < 0.05) continue;

        if (gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) {
            [containerCandidates addObject:v];
        } else if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) {
            [fallbackCandidates addObject:v];
        }

        // Skip subviews of completely offscreen scroll cells to stay fast within node budget
        if (v != sv && ([v isKindOfClass:[UITableViewCell class]] || [v isKindOfClass:[UICollectionViewCell class]])) {
            CGRect cr = [v convertRect:v.bounds toView:win];
            if (!CGRectIntersectsRect(cr, win.bounds)) continue;
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    UIView *bestContainer = [self pickBestPlayerFromCandidates:containerCandidates inWindow:win probeEdge:probeEdge];
    UIView *bestFallback = [self pickBestPlayerFromCandidates:fallbackCandidates inWindow:win probeEdge:probeEdge];

    UIView *bestPlayer = nil;
    if (bestContainer) {
        CGRect r = [bestContainer convertRect:bestContainer.bounds toView:win];
        if (CGRectGetMaxY(r) < winH - 4.0) {
            bestPlayer = bestContainer;
        }
    }
    if (!bestPlayer) {
        bestPlayer = bestFallback ?: bestContainer;
    }

    if (bestPlayer) {
        gFoundPlayer = YES;
    }
    self.cachedPlayer = bestPlayer;
}

- (void)searchViewTreeInWindow:(UIWindow *)win {
    if (!win) return;
    CGFloat winH = win.bounds.size.height;
    CGFloat probeEdge = gSettledEdge > 100.0 ? gSettledEdge : (winH - 84.0);

    UIView *foundTabBar = nil;
    NSMutableArray<UIView *> *containerCandidates = [NSMutableArray array];
    NSMutableArray<UIView *> *fallbackCandidates = [NSMutableArray array];

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:win];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 650) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (v == self.outerHost || v == self.scrimView) continue;

        if (LGFIsFeedProgressBar(v, win)) {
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
            [containerCandidates addObject:v];
        } else if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) {
            [fallbackCandidates addObject:v];
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    if (foundTabBar) {
        gFoundTabBar = YES;
        self.cachedTabBar = foundTabBar;
    }

    UIView *bestContainer = [self pickBestPlayerFromCandidates:containerCandidates inWindow:win probeEdge:probeEdge];
    UIView *bestFallback = [self pickBestPlayerFromCandidates:fallbackCandidates inWindow:win probeEdge:probeEdge];

    UIView *bestPlayer = nil;
    if (bestContainer) {
        CGRect r = [bestContainer convertRect:bestContainer.bounds toView:win];
        if (CGRectGetMaxY(r) < winH - 4.0) {
            bestPlayer = bestContainer;
        }
    }
    if (!bestPlayer) {
        bestPlayer = bestFallback ?: bestContainer;
    }

    if (bestPlayer) {
        gFoundPlayer = YES;
        UIScrollView *sv = [self findAncestorScrollViewForPlayer:bestPlayer inWindow:win];
        if (sv) {
            self.cachedFeedScrollView = sv;
        }
    }
    self.cachedPlayer = bestPlayer;
}

- (void)tick {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;

    UIWindow *win = LGFKeyWindow();
    if (!win) return;

    CFTimeInterval now = CACurrentMediaTime();
    BOOL missingCore = !self.cachedTabBar || self.cachedTabBar.window != win ||
                       !self.cachedFeedScrollView || self.cachedFeedScrollView.window != win;

    if (missingCore || (now - self.lastTreeSearchTime >= 0.40)) {
        self.lastTreeSearchTime = now;
        [self searchViewTreeInWindow:win];
    } else {
        [self fastScanFeedScrollView:win];
    }

    UIView *tabBar = self.cachedTabBar;
    UIScrollView *feedSV = self.cachedFeedScrollView;

    // Immediately restore when leaving the video feed (Inbox, Profile, modal, etc.)
    if (!tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.05 ||
        !feedSV || feedSV.window != win || feedSV.hidden || feedSV.alpha < 0.05) {
        self.consecutivePlayerMisses = 0;
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    UIView *player = self.cachedPlayer;
    if (!player || player.window != win || player.hidden || player.alpha < 0.05) {
        self.consecutivePlayerMisses++;
        if (self.consecutivePlayerMisses >= 12) {
            [self restoreHiddenBackgroundsAndHideOverlays];
        }
        return;
    }
    self.consecutivePlayerMisses = 0;

    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGFloat tabBarTop = CGRectGetMinY([tabBar convertRect:tabBar.bounds toView:win]);

    // Lock settledEdge when a resting cell sits cleanly above the tab bar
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

    if (self.scrimView.superview != host) {
        [host insertSubview:self.scrimView belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.scrimView] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.scrimView belowSubview:tabBar];
    }

    CGFloat overlap = 44.0;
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
        @(0.30 * ovRatio),
        @(0.60 * ovRatio),
        @(0.85 * ovRatio),
        @(1.00 * ovRatio),
        @1.0
    ];

    self.blurContainer.frame = self.outerHost.bounds;
    if (self.fallbackBlurView) {
        self.fallbackBlurView.frame = self.outerHost.bounds;
    }

    self.topClip.frame = CGRectMake(0.0, 0.0, winW, actualOverlap + 1.0);
    self.bottomClip.frame = CGRectMake(0.0, actualOverlap, winW, MAX(1.0, winH - edge));

    CGFloat playerW = playerRectInWin.size.width;
    CGFloat playerH = playerRectInWin.size.height;
    CGFloat playerMidX = CGRectGetMidX(playerRectInWin);
    CGFloat topCenterY = (playerRectInWin.origin.y - hostTopY) + playerH * 0.5;
    CGFloat yLocal = MIN(playerH, MAX(0.0, edge - playerRectInWin.origin.y));
    CGFloat bottomCenterY = yLocal - playerH * 0.5;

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
        self.portalBottom.center = CGPointMake(playerMidX, bottomCenterY);
        self.portalBottom.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (self.portalBottomLayer) {
        self.portalBottomLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        self.portalBottomLayer.position = CGPointMake(playerMidX, bottomCenterY);
        self.portalBottomLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    self.scrimView.frame = outerHostRect;
    self.scrimLayer.frame = self.scrimView.bounds;
    self.scrimLayer.locations = @[@0.0, @(ovRatio), @1.0];
    self.scrimView.hidden = NO;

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

static void LGFHandleTrackedView(UIView *view) {
    if (gClsTTKTabBar && [view isKindOfClass:gClsTTKTabBar]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:view];
    } else if (!gClsTTKTabBar && [view isKindOfClass:[UITabBar class]]) {
        [[LGFEdgeBlurManager shared] noteTabBarSeen:view];
    } else if (LGFIsFeedProgressBar(view, view.window)) {
        LGFTrackProgressBar(view);
    }
}

static void lgf_UIView_layoutSubviews(UIView *self, SEL _cmd) {
    if (orig_UIView_layoutSubviews) {
        orig_UIView_layoutSubviews(self, _cmd);
    }
    LGFHandleTrackedView(self);
}

static void lgf_UIView_didMoveToWindow(UIView *self, SEL _cmd) {
    if (orig_UIView_didMoveToWindow) {
        orig_UIView_didMoveToWindow(self, _cmd);
    }
    if (self.window) {
        LGFHandleTrackedView(self);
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
                    [[LGFEdgeBlurManager shared] fastScanFeedScrollView:self];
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
                            // Vertical swipe to next video: cancel scrub state immediately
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
// Diagnostic Banner (shown 6s after launch for 4s)
// ============================================================================

static void LGFShowDiagnosticBanner(void) {
    NSString *status = [NSString stringWithFormat:
        @"LGF v3 | tabBar %@ | player %@ | progress %@ | portal %@ | blurFilter %@",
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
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

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGFShowDiagnosticBanner();
        });
    });
}
