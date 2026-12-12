#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ============================================================================
// LiquidGlassEdgeFix.dylib
// 1. Instagram-style live mirrored & blurred ambient extension behind TikTok's
//    bottom Liquid Glass tab bar (replaces solid black backdrop).
// 2. Auto-hides TikTok's bottom timeline/progress scrubber when idle; smoothly
//    reveals it only while actively scrubbing.
// ============================================================================

static BOOL gLGFIsScrubbing = NO;
static NSTimer *gLGFHideScrubberTimer = nil;
static NSHashTable<UIView *> *gLGFTrackedSliders = nil;

static void LGFScheduleHideScrubber(void);
static void LGFSetScrubbing(BOOL scrubbing);

// Helper: check if a class name corresponds to TikTok's bottom progress slider
static BOOL LGFIsProgressSliderView(UIView *view) {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if (!cls) return NO;

    // Exclude GTok settings sliders and non-feed controls
    if ([cls hasPrefix:@"GTok"]) return NO;

    BOOL nameMatches =
        ([cls rangeOfString:@"ProgressSlider" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
        ([cls rangeOfString:@"ProgressBar" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
        ([cls rangeOfString:@"PlayInteractionProgress" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
        ([cls rangeOfString:@"FeedProgress" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
        ([cls rangeOfString:@"SeekBar" options:NSCaseInsensitiveSearch].location != NSNotFound);

    if (!nameMatches) return NO;

    // Verify geometry: horizontal thin bar in the bottom region of the screen
    UIWindow *win = view.window;
    if (!win) return YES; // track early; geometry re-checked on layout
    CGRect frameInWin = [view convertRect:view.bounds toView:win];
    CGFloat screenH = win.bounds.size.height;
    CGFloat screenW = win.bounds.size.width;
    if (screenH < 300 || screenW < 200) return NO;

    BOOL isNearBottom = (CGRectGetMaxY(frameInWin) > screenH - 180.0);
    BOOL isThinHorizontal = (frameInWin.size.height <= 64.0 && frameInWin.size.width >= screenW * 0.45);
    return (isNearBottom && isThinHorizontal);
}

static BOOL LGFIsTabBarView(UIView *view) {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    return ([cls isEqualToString:@"TTKTabBar"] ||
            [cls isEqualToString:@"AWETabBar"] ||
            [view isKindOfClass:[UITabBar class]]);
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

static BOOL LGFIsOnVideoFeed(UIView *root) {
    if (!root) return NO;
    // Detect visible AWEFeedCell / AWEFeedCellView / TTVideoEngine / AVPlayerLayer in active hierarchy
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 400) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;
        if (v.hidden || v.alpha < 0.05) continue;
        NSString *cls = NSStringFromClass([v class]);
        if ([cls containsString:@"AWEFeedCell"] ||
            [cls containsString:@"TTVideoEngine"] ||
            [cls containsString:@"AWEAwemePlayVideo"]) {
            CGRect r = [v convertRect:v.bounds toView:root];
            if (r.size.height > root.bounds.size.height * 0.5 &&
                CGRectIntersectsRect(r, root.bounds)) {
                return YES;
            }
        }
        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
    return NO;
}

// ============================================================================
// Simultaneous Touch Observer Gesture (never blocks TikTok's own scrubbing)
// ============================================================================

@interface LGFScrubObserver : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)attachToSlider:(UIView *)slider;
@end

@implementation LGFScrubObserver

+ (instancetype)shared {
    static LGFScrubObserver *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [LGFScrubObserver new];
    });
    return instance;
}

- (void)attachToSlider:(UIView *)slider {
    if (!slider) return;
    static const void *kAttachedKey = &kAttachedKey;
    if (objc_getAssociatedObject(slider, kAttachedKey)) return;
    objc_setAssociatedObject(slider, kAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UILongPressGestureRecognizer *gr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTouch:)];
    gr.minimumPressDuration = 0.0;
    gr.allowableMovement = 1000.0;
    gr.cancelsTouchesInView = NO;
    gr.delaysTouchesBegan = NO;
    gr.delaysTouchesEnded = NO;
    gr.delegate = self;
    [slider addGestureRecognizer:gr];

    if ([slider isKindOfClass:[UIControl class]]) {
        UIControl *ctrl = (UIControl *)slider;
        [ctrl addTarget:self action:@selector(controlTouchDown:) forControlEvents:UIControlEventTouchDown | UIControlEventValueChanged];
        [ctrl addTarget:self action:@selector(controlTouchUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
}

- (void)handleTouch:(UILongPressGestureRecognizer *)gr {
    switch (gr.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            LGFSetScrubbing(YES);
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            LGFScheduleHideScrubber();
            break;
        default:
            break;
    }
}

- (void)controlTouchDown:(id)sender {
    LGFSetScrubbing(YES);
}

- (void)controlTouchUp:(id)sender {
    LGFScheduleHideScrubber();
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

@end

// ============================================================================
// Ambient Edge-Extension Blur Backdrop (Instagram Reels style)
// ============================================================================

@interface LGFEdgeBlurManager : NSObject
@property (nonatomic, strong) UIView *backdropContainer;
@property (nonatomic, strong) UIImageView *mirroredStripView;
@property (nonatomic, strong) UIVisualEffectView *blurEffectView;
@property (nonatomic, strong) CAGradientLayer *topFeatherMask;
@property (nonatomic, strong) CAGradientLayer *bottomScrimLayer;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, weak) UIView *trackedTabBar;
@property (nonatomic, assign) BOOL isCapturing;
+ (instancetype)shared;
- (void)attachBehindTabBar:(UIView *)tabBar;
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
        _backdropContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _backdropContainer.userInteractionEnabled = NO;
        _backdropContainer.clipsToBounds = YES;
        _backdropContainer.backgroundColor = [UIColor clearColor];

        // Mirrored bottom strip of video so edge colors flow seamlessly behind Liquid Glass
        _mirroredStripView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _mirroredStripView.contentMode = UIViewContentModeScaleToFill;
        _mirroredStripView.transform = CGAffineTransformMakeScale(1.0, -1.0);
        _mirroredStripView.userInteractionEnabled = NO;
        [_backdropContainer addSubview:_mirroredStripView];

        // Soft Instagram-style blur overlay on top of the mirrored extension
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        _blurEffectView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurEffectView.userInteractionEnabled = NO;
        _blurEffectView.alpha = 0.92;
        [_backdropContainer addSubview:_blurEffectView];

        // Subtle dark depth gradient for icon/glass legibility
        _bottomScrimLayer = [CAGradientLayer layer];
        _bottomScrimLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.22].CGColor
        ];
        _bottomScrimLayer.startPoint = CGPointMake(0.5, 0.0);
        _bottomScrimLayer.endPoint = CGPointMake(0.5, 1.0);
        [_backdropContainer.layer addSublayer:_bottomScrimLayer];

        // Soft feather mask at top edge so video blends smoothly into blurred extension
        _topFeatherMask = [CAGradientLayer layer];
        _topFeatherMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.85].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.0].CGColor
        ];
        _topFeatherMask.locations = @[@0.0, @0.24, @1.0];
        _topFeatherMask.startPoint = CGPointMake(0.5, 0.0);
        _topFeatherMask.endPoint = CGPointMake(0.5, 1.0);
        _backdropContainer.layer.mask = _topFeatherMask;

        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
        if (@available(iOS 15.0, *)) {
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(10, 18, 15);
        } else {
            _displayLink.preferredFramesPerSecond = 15;
        }
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (void)clearOpaqueBlackOnTabBar:(UIView *)tabBar {
    if (!tabBar) return;
    if (tabBar.backgroundColor && !CGColorEqualToColor(tabBar.backgroundColor.CGColor, [UIColor clearColor].CGColor)) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([tabBar.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
            if (r < 0.08 && g < 0.08 && b < 0.08 && a > 0.2) {
                tabBar.backgroundColor = [UIColor clearColor];
            }
        }
    }
    // Clear flat solid-black background subviews inside tab bar while preserving Liquid Glass / visual effect views
    for (UIView *sub in tabBar.subviews) {
        if ([sub isKindOfClass:[UIVisualEffectView class]]) continue;
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"Glass"] || [cls containsString:@"Button"] || [cls containsString:@"Content"]) continue;
        if (sub.frame.size.width >= tabBar.bounds.size.width * 0.9 &&
            sub.frame.size.height >= tabBar.bounds.size.height * 0.6 &&
            sub.backgroundColor) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([sub.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                if (r < 0.08 && g < 0.08 && b < 0.08 && a > 0.3) {
                    sub.backgroundColor = [UIColor clearColor];
                }
            }
        }
    }
}

- (void)attachBehindTabBar:(UIView *)tabBar {
    if (!tabBar || !tabBar.superview) return;
    self.trackedTabBar = tabBar;
    [self clearOpaqueBlackOnTabBar:tabBar];

    UIView *parent = tabBar.superview;
    if (self.backdropContainer.superview != parent) {
        [self.backdropContainer removeFromSuperview];
        [parent insertSubview:self.backdropContainer belowSubview:tabBar];
    } else {
        NSUInteger idxBackdrop = [parent.subviews indexOfObject:self.backdropContainer];
        NSUInteger idxTabBar = [parent.subviews indexOfObject:tabBar];
        if (idxBackdrop > idxTabBar) {
            [parent insertSubview:self.backdropContainer belowSubview:tabBar];
        }
    }

    CGFloat featherOverlap = 26.0;
    CGRect tbFrame = tabBar.frame;
    CGFloat parentH = parent.bounds.size.height;
    CGFloat y = MAX(0, tbFrame.origin.y - featherOverlap);
    CGFloat h = MAX(tbFrame.size.height + featherOverlap, parentH - y);
    CGRect targetFrame = CGRectMake(0, y, parent.bounds.size.width, h);

    if (!CGRectEqualToRect(self.backdropContainer.frame, targetFrame)) {
        self.backdropContainer.frame = targetFrame;
        self.mirroredStripView.frame = self.backdropContainer.bounds;
        self.blurEffectView.frame = self.backdropContainer.bounds;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.bottomScrimLayer.frame = self.backdropContainer.bounds;
        self.topFeatherMask.frame = self.backdropContainer.bounds;
        [CATransaction commit];
    }
}

- (void)tick {
    if (self.isCapturing) return;
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;

    UIView *tabBar = self.trackedTabBar;
    UIWindow *win = tabBar.window ?: LGFKeyWindow();
    if (!tabBar || !win || tabBar.hidden || tabBar.alpha < 0.05) {
        self.backdropContainer.alpha = 0.0;
        return;
    }

    [self attachBehindTabBar:tabBar];

    // Only show ambient video blur when a video feed is actively on screen
    BOOL onFeed = LGFIsOnVideoFeed(win);
    if (!onFeed) {
        if (self.backdropContainer.alpha > 0.01) {
            [UIView animateWithDuration:0.18 animations:^{
                self.backdropContainer.alpha = 0.0;
            }];
        }
        return;
    }

    CGRect tbInWin = [tabBar convertRect:tabBar.bounds toView:win];
    CGFloat stripHeight = 76.0;
    CGFloat sampleY = MAX(0, tbInWin.origin.y - stripHeight - 2.0);
    CGFloat width = win.bounds.size.width;
    if (width < 50 || sampleY < 50) return;

    self.isCapturing = YES;
    BOOL prevHidden = self.backdropContainer.hidden;
    self.backdropContainer.hidden = YES;

    // Low-res (0.2x) snapshot of only the 76pt video strip right above the hotbar (~78x15 px -> ultra fast!)
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 0.2;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width, stripHeight) format:fmt];
    UIImage *stripImage = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        CGContextTranslateCTM(ctx.CGContext, 0, -sampleY);
        [win drawViewHierarchyInRect:win.bounds afterScreenUpdates:NO];
    }];

    self.backdropContainer.hidden = prevHidden;
    self.isCapturing = NO;

    if (stripImage) {
        self.mirroredStripView.image = stripImage;
        if (self.backdropContainer.alpha < 0.99) {
            [UIView animateWithDuration:0.20 animations:^{
                self.backdropContainer.alpha = 1.0;
            }];
        }
    }
}

@end

// ============================================================================
// Scrubber Visibility Coordinator
// ============================================================================

static void LGFApplyAlphaToTrackedSliders(BOOL animated) {
    CGFloat targetAlpha = gLGFIsScrubbing ? 1.0 : 0.0;
    NSArray<UIView *> *sliders = gLGFTrackedSliders.allObjects;
    void (^apply)(void) = ^{
        for (UIView *slider in sliders) {
            if (!slider.window) continue;
            if (LGFIsProgressSliderView(slider)) {
                // Keep hidden = NO & userInteractionEnabled = YES so user can drag anytime!
                slider.hidden = NO;
                slider.userInteractionEnabled = YES;
                slider.alpha = targetAlpha;
            }
        }
    };
    if (animated) {
        [UIView animateWithDuration:(gLGFIsScrubbing ? 0.14 : 0.24)
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

static void LGFSetScrubbing(BOOL scrubbing) {
    [gLGFHideScrubberTimer invalidate];
    gLGFHideScrubberTimer = nil;
    if (gLGFIsScrubbing != scrubbing) {
        gLGFIsScrubbing = scrubbing;
        LGFApplyAlphaToTrackedSliders(YES);
    }
}

static void LGFScheduleHideScrubber(void) {
    [gLGFHideScrubberTimer invalidate];
    gLGFHideScrubberTimer = [NSTimer scheduledTimerWithTimeInterval:0.38 repeats:NO block:^(NSTimer * _Nonnull timer) {
        gLGFIsScrubbing = NO;
        LGFApplyAlphaToTrackedSliders(YES);
    }];
}

// ============================================================================
// Objective-C Method Swizzling
// ============================================================================

static void (*orig_UIView_layoutSubviews)(id, SEL) = NULL;
static void (*orig_UIView_setAlpha)(id, SEL, CGFloat) = NULL;
static BOOL (*orig_isShowStableProgressSlider)(id, SEL) = NULL;
static BOOL (*orig_progressBarVisible)(id, SEL) = NULL;

static void lgf_UIView_layoutSubviews(UIView *self, SEL _cmd) {
    if (orig_UIView_layoutSubviews) {
        orig_UIView_layoutSubviews(self, _cmd);
    }

    if (LGFIsTabBarView(self)) {
        [[LGFEdgeBlurManager shared] attachBehindTabBar:self];
    } else if (LGFIsProgressSliderView(self)) {
        if (!gLGFTrackedSliders) {
            gLGFTrackedSliders = [NSHashTable weakObjectsHashTable];
        }
        [gLGFTrackedSliders addObject:self];
        [[LGFScrubObserver shared] attachToSlider:self];
        if (!gLGFIsScrubbing && self.alpha > 0.01) {
            if (orig_UIView_setAlpha) {
                orig_UIView_setAlpha(self, @selector(setAlpha:), 0.0);
            }
        }
    }
}

static void lgf_UIView_setAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    if (!gLGFIsScrubbing && gLGFTrackedSliders && [gLGFTrackedSliders containsObject:self]) {
        if (LGFIsProgressSliderView(self)) {
            alpha = 0.0;
        }
    }
    if (orig_UIView_setAlpha) {
        orig_UIView_setAlpha(self, _cmd, alpha);
    }
}

static BOOL lgf_isShowStableProgressSlider(id self, SEL _cmd) {
    return gLGFIsScrubbing;
}

static BOOL lgf_progressBarVisible(id self, SEL _cmd) {
    return gLGFIsScrubbing;
}

static void LGFSwizzle(Class cls, SEL sel, IMP replacement, IMP *originalOut) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    IMP orig = method_setImplementation(m, replacement);
    if (originalOut) *originalOut = orig;
}

__attribute__((constructor))
static void LGFInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // Disable GTok's forced always-visible progress bar if enabled
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"GTokForceProgressBar"];

        LGFSwizzle([UIView class], @selector(layoutSubviews), (IMP)lgf_UIView_layoutSubviews, (IMP *)&orig_UIView_layoutSubviews);
        LGFSwizzle([UIView class], @selector(setAlpha:), (IMP)lgf_UIView_setAlpha, (IMP *)&orig_UIView_setAlpha);

        Class progressMgr = NSClassFromString(@"AWEPlayInteractionProgressManager");
        if (progressMgr) {
            LGFSwizzle(progressMgr, NSSelectorFromString(@"isShowStableProgressSlider"), (IMP)lgf_isShowStableProgressSlider, (IMP *)&orig_isShowStableProgressSlider);
            LGFSwizzle(progressMgr, NSSelectorFromString(@"progressBarVisible"), (IMP)lgf_progressBarVisible, (IMP *)&orig_progressBarVisible);
        }
    });
}
