#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>
#import <stddef.h>
#import <stdint.h>
#import <string.h>

// ============================================================================
// LiquidGlassEdgeFix v11 (Decoupled per-cell blur, zero hotbar resize, scroll-crash-proof)
//
// Features:
// - Per-cell bottom blur overlay (LGFCellBlurOverlay) attached directly inside
//   each video feed cell, completely independent of the floating hotbar.
// - Silent pure-white progress bar (hidden when idle, visible only while scrubbing).
// - Adaptive CADisplayLink FPS + pause in background; zero startup banner.
// - Hotbar size customization completely removed — 100% native TikTok + GTok hotbar
//   layout & buttons (zero icon/tab swaps).
//
// Fixes:
// 1. Scroll crash fix:
//    - Never mutates parent.subviews synchronously inside didMoveToWindow or
//      removeFromSuperview, and never hooks removeFromSuperview or non-existent
//      methods on AWEVideoPlayerView.
//    - Never touches UIKit synchronously from LGFCellBlurOverlay -dealloc.
//    - Verifies player.superview == parent before insertSubview:aboveSubview:.
//    - Never calls copyPixelBuffer while scrolling or on incoming/outgoing cells;
//      uses geometry + cover UIImageView during scroll, and only samples live
//      TTPlayerView.copyPixelBuffer when completely settled & playing, with
//      CFGetTypeID == CVPixelBufferGetTypeID(), strict 8-bit format whitelist
//      (420v/420f/BGRA), and method type-encoding checks for videoAreaFrame/rotateType.
// 2. Ultra-smooth invisible bottom blur transition (28pt 9-stop smoothstep mask,
//    natural -1.0x reflection with 2pt seam overlap, 0.00-start matte veil,
//    no blackSkirtView, no -2.6x stretching).
// 3. Arbitrary-height black-bottom video detection (geometry gap >2.5pt +
//    cover image & settled live frame pixel sampling right above dock seam).
// 4. Keeps both per-cell bottom blur AND custom GTok Liquid Glass rendering
//    continuously across Comments, Settings, Profile, and other menus with
//    zero black flash and zero stock Liquid Glass flash.
// 5. Restores double-tap on Profile button in hotbar to switch accounts using
//    TikTok's native TTKTabBarProfileItem (customHandleDoubleClick /
//    customHandleLongPress) + AB-test unlock + reliable sendEvent fallback.
// ============================================================================

typedef void (*LGFGTokTabBarFn)(UIView *);

// Dynamic CoreVideo / CoreFoundation typedefs & function pointers (loaded via dlsym)
typedef void *LGFCVPixelBufferRef;
typedef int32_t (*LGFCVLockFn)(LGFCVPixelBufferRef, uint64_t);
typedef int32_t (*LGFCVUnlockFn)(LGFCVPixelBufferRef, uint64_t);
typedef uint32_t (*LGFCVFormatFn)(LGFCVPixelBufferRef);
typedef Boolean (*LGFCVIsPlanarFn)(LGFCVPixelBufferRef);
typedef size_t (*LGFCVDimFn)(LGFCVPixelBufferRef);
typedef void *(*LGFCVBaseFn)(LGFCVPixelBufferRef);
typedef size_t (*LGFCVPlaneDimFn)(LGFCVPixelBufferRef, size_t);
typedef void *(*LGFCVPlaneBaseFn)(LGFCVPixelBufferRef, size_t);
typedef void (*LGFCVReleaseFn)(LGFCVPixelBufferRef);
typedef unsigned long (*LGFCVTypeIDFn)(void);
typedef unsigned long (*LGFCFGetTypeIDFn)(const void *);

static LGFCVLockFn gCVLock = NULL;
static LGFCVUnlockFn gCVUnlock = NULL;
static LGFCVFormatFn gCVFormat = NULL;
static LGFCVIsPlanarFn gCVIsPlanar = NULL;
static LGFCVDimFn gCVWidth = NULL;
static LGFCVDimFn gCVHeight = NULL;
static LGFCVDimFn gCVBytesPerRow = NULL;
static LGFCVBaseFn gCVBaseAddr = NULL;
static LGFCVPlaneDimFn gCVPlaneWidth = NULL;
static LGFCVPlaneDimFn gCVPlaneHeight = NULL;
static LGFCVPlaneDimFn gCVPlaneBytesPerRow = NULL;
static LGFCVPlaneBaseFn gCVPlaneBaseAddr = NULL;
static LGFCVReleaseFn gCVRelease = NULL;
static LGFCVTypeIDFn gCVGetTypeID = NULL;
static LGFCFGetTypeIDFn gCFGetTypeID = NULL;
static BOOL gCVAvailable = NO;

// Cached runtime classes
static Class gClsTTKTabBar = Nil;
static Class gClsTTKFakeTabBar = Nil;
static Class gClsTTKTabBarController = Nil;
static Class gClsTTKTabBarButton = Nil;
static Class gClsTTKTabBarProfileItem = Nil;
static Class gClsTTKHybridABTest = Nil;
static Class gClsAWEUserService = Nil;
static Class gClsTMUserServiceImp = Nil;
static Class gClsTTKFeedPlayerContainer = Nil;
static Class gClsAWEVideoPlayerView = Nil;
static Class gClsTTPlayerView = Nil;
static Class gClsProgressBar = Nil;
static Class gClsDemaciaSlider = Nil;
static Class gClsTTKTabBarBlurView = Nil;
static Class gClsUIPortalView = Nil;
static Class gClsCAPortalLayer = Nil;
static Class gClsCAFilter = Nil;
static Class gClsAVPlayerLayer = Nil;

// GTok exported functions
static LGFGTokTabBarFn gGTokGlassApply = NULL;
static LGFGTokTabBarFn gGTokOrganizerLayout = NULL;
static BOOL gApplyingGTokStyle = NO;
static CFTimeInterval gLastProfileDoubleTapTime = 0.0;
static CFTimeInterval gLastDeferredGTokTime = 0.0;
static CFTimeInterval gLastTouchMoveTime = 0.0;

// Cached GTok custom glass appearance (prevents stock Liquid Glass flash during any transition)
static UIVisualEffect *gCachedGTokEffect = nil;
static UIUserInterfaceStyle gCachedGTokInterfaceStyle = UIUserInterfaceStyleUnspecified;
static UIColor *gCachedGTokGlassBgColor = nil;
static UIColor *gCachedGTokContentBgColor = nil;
static CGFloat gCachedGTokCornerRadius = -1.0;
static CALayerCornerCurve gCachedGTokCornerCurve = nil;
static float gCachedGTokShadowOpacity = -1.0f;
static CGFloat gCachedGTokShadowRadius = -1.0;
static CGSize gCachedGTokShadowOffset = {0, 0};
static UIColor *gCachedGTokShadowColor = nil;
static UIColor *gCachedGTokPillBgColor = nil;
static BOOL gHasCachedGTokGlass = NO;

// Shared state
static CGFloat gSettledEdge = 0.0;
static NSHashTable<UIView *> *gAllPlayers = nil;
static NSMapTable<UIView *, id> *gOverlayByPlayer = nil;
static NSHashTable<UIView *> *gAllTabBars = nil;

// Scrubbing state
static BOOL gIsScrubbing = NO;
static NSTimer *gHideScrubberTimer = nil;
static NSHashTable<UIView *> *gTrackedProgressBars = nil;
static NSHashTable<UITouch *> *gCandidateScrubTouches = nil;
static NSHashTable<UITouch *> *gActiveScrubTouches = nil;

// Associated object keys
static const void *kOrigMaskKey = &kOrigMaskKey;
static const void *kEmptyMaskKey = &kEmptyMaskKey;
static const void *kTouchStartPtKey = &kTouchStartPtKey;
static const void *kStyledWhiteKey = &kStyledWhiteKey;
static const void *kProfileGesturesConfiguredKey = &kProfileGesturesConfiguredKey;
static const void *kImageBlackBottomCacheKey = &kImageBlackBottomCacheKey;

// Forward declarations
static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);
static void LGFStyleProgressBarWhiteOnce(UIView *bar);
static void LGFEnforceGTokGlassStyle(UIView *tabBar);
static void LGFScheduleDeferredGTokEnforce(UIView *tabBar);
static void LGFEnableProfileButtonGestures(UIView *tabBar);
static UIView *LGFFindProfileTabButton(UIView *tabBar);
static void LGFTriggerProfileAccountSwitch(void);
static UIView *LGFFindLiquidGlassChromeView(UIView *tabBar);
static UIView *LGFFindSelectionPillView(UIView *tabBar, UIView *chromeView);
static void LGFCaptureGTokGlassSnapshot(UIView *tabBar);
static void LGFCloneGTokGlassFromTabBar(UIView *tabBar, UIView *targetRoot);

static void LGFResolveGTokSymbols(void) {
    if (!gGTokGlassApply) {
        gGTokGlassApply = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "_Z20GTokTabBarGlassApplyP6UIView");
        if (!gGTokGlassApply) {
            gGTokGlassApply = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "__Z20GTokTabBarGlassApplyP6UIView");
        }
    }
    if (!gGTokOrganizerLayout) {
        gGTokOrganizerLayout = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "_Z28GTokTabBarOrganizerLayoutBarP6UIView");
        if (!gGTokOrganizerLayout) {
            gGTokOrganizerLayout = (LGFGTokTabBarFn)dlsym(RTLD_DEFAULT, "__Z28GTokTabBarOrganizerLayoutBarP6UIView");
        }
    }
}

static void LGFResolveCoreVideoSymbols(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gCVLock = (LGFCVLockFn)dlsym(RTLD_DEFAULT, "CVPixelBufferLockBaseAddress");
        gCVUnlock = (LGFCVUnlockFn)dlsym(RTLD_DEFAULT, "CVPixelBufferUnlockBaseAddress");
        gCVFormat = (LGFCVFormatFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetPixelFormatType");
        gCVIsPlanar = (LGFCVIsPlanarFn)dlsym(RTLD_DEFAULT, "CVPixelBufferIsPlanar");
        gCVWidth = (LGFCVDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetWidth");
        gCVHeight = (LGFCVDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetHeight");
        gCVBytesPerRow = (LGFCVDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetBytesPerRow");
        gCVBaseAddr = (LGFCVBaseFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetBaseAddress");
        gCVPlaneWidth = (LGFCVPlaneDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetWidthOfPlane");
        gCVPlaneHeight = (LGFCVPlaneDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetHeightOfPlane");
        gCVPlaneBytesPerRow = (LGFCVPlaneDimFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetBytesPerRowOfPlane");
        gCVPlaneBaseAddr = (LGFCVPlaneBaseFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetBaseAddressOfPlane");
        gCVRelease = (LGFCVReleaseFn)dlsym(RTLD_DEFAULT, "CVPixelBufferRelease");
        gCVGetTypeID = (LGFCVTypeIDFn)dlsym(RTLD_DEFAULT, "CVPixelBufferGetTypeID");
        gCFGetTypeID = (LGFCFGetTypeIDFn)dlsym(RTLD_DEFAULT, "CFGetTypeID");
        gCVAvailable = (gCVLock && gCVUnlock && gCVFormat && gCVIsPlanar &&
                        gCVWidth && gCVHeight && gCVBytesPerRow && gCVBaseAddr &&
                        gCVPlaneWidth && gCVPlaneHeight && gCVPlaneBytesPerRow && gCVPlaneBaseAddr &&
                        gCVRelease && gCVGetTypeID && gCFGetTypeID);
    });
}

static UIWindow *LGFKeyWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive &&
            scene.activationState != UISceneActivationStateForegroundInactive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.hidden || w.alpha < 0.01) continue;
            if (w.isKeyWindow) return w;
            if (!fallback) fallback = w;
        }
    }
    return fallback;
}

static void LGFInitCachedClasses(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gClsTTKTabBar = NSClassFromString(@"TTKTabBar");
        gClsTTKFakeTabBar = NSClassFromString(@"TTKFakeTabBar");
        gClsTTKTabBarController = NSClassFromString(@"TTKTabBarController");
        gClsTTKTabBarButton = NSClassFromString(@"TTKTabBarButton");
        gClsTTKTabBarProfileItem = NSClassFromString(@"TTKTabBarProfileItem");
        gClsTTKHybridABTest = NSClassFromString(@"TTKHybridABTest");
        gClsAWEUserService = NSClassFromString(@"AWEUserService");
        gClsTMUserServiceImp = NSClassFromString(@"TMUserServiceImp");
        gClsTTKFeedPlayerContainer = NSClassFromString(@"TTKFeedPlayerContainerView");
        gClsAWEVideoPlayerView = NSClassFromString(@"AWEVideoPlayerView");
        gClsTTPlayerView = NSClassFromString(@"TTPlayerView");
        gClsProgressBar = NSClassFromString(@"AWEFeedPlayerBottomProgressBar");
        gClsDemaciaSlider = NSClassFromString(@"AWEDemaciaPlayerProgressSlider");
        gClsTTKTabBarBlurView = NSClassFromString(@"TTKTabBarBlurView");
        gClsUIPortalView = NSClassFromString(@"_UIPortalView");
        gClsCAPortalLayer = NSClassFromString(@"CAPortalLayer");
        gClsCAFilter = NSClassFromString(@"CAFilter");
        gClsAVPlayerLayer = NSClassFromString(@"AVPlayerLayer");

        LGFResolveGTokSymbols();
        LGFResolveCoreVideoSymbols();

        gAllPlayers = [NSHashTable weakObjectsHashTable];
        gOverlayByPlayer = [NSMapTable weakToStrongObjectsMapTable];
        gAllTabBars = [NSHashTable weakObjectsHashTable];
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
// Swift Subview Reader, Glass/Pill Discovery, Snapshot Cloning & Account Switch
// ============================================================================

static UIView *LGFReadSwiftSubviewIvar(UIView *owner, const char *ivarName) {
    if (!owner || !ivarName) return nil;
    Class cls = object_getClass(owner);
    while (cls && cls != [UIResponder class] && cls != [NSObject class]) {
        Ivar iv = class_getInstanceVariable(cls, ivarName);
        if (iv) {
            ptrdiff_t off = ivar_getOffset(iv);
            if (off > 0) {
                uintptr_t raw = 0;
                memcpy(&raw, (const uint8_t *)(__bridge const void *)owner + off, sizeof(uintptr_t));
                if (raw > 0x10000 && (raw & 0x7) == 0) {
                    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:owner];
                    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
                    NSInteger visited = 0;
                    while (queue.count > 0 && visited < 80) {
                        UIView *v = queue.firstObject;
                        NSInteger d = [depths.firstObject integerValue];
                        [queue removeObjectAtIndex:0];
                        [depths removeObjectAtIndex:0];
                        visited++;
                        if (v != owner && (uintptr_t)(__bridge const void *)v == raw) {
                            return v;
                        }
                        if (d < 3) {
                            for (UIView *sub in v.subviews) {
                                [queue addObject:sub];
                                [depths addObject:@(d + 1)];
                            }
                        }
                    }
                }
            }
            break;
        }
        cls = class_getSuperclass(cls);
    }
    return nil;
}

static BOOL LGFIsProtectedTabGlassView(UIView *v) {
    if (!v) return NO;
    NSString *cls = NSStringFromClass([v class]);
    return ([cls containsString:@"Glass"] ||
            [cls containsString:@"Pill"] ||
            [cls containsString:@"Selection"] ||
            [cls containsString:@"Button"] ||
            [cls containsString:@"Content"] ||
            [cls containsString:@"GTok"] ||
            [cls containsString:@"Platter"] ||
            [cls containsString:@"Capsule"]);
}

static UIView *LGFFindLiquidGlassChromeView(UIView *tabBar) {
    if (!tabBar) return nil;
    UIView *ivarView = LGFReadSwiftSubviewIvar(tabBar, "$__lazy_storage_$_liquidGlassChromeLayer");
    if ([ivarView isKindOfClass:[UIVisualEffectView class]]) {
        return ivarView;
    }

    CGFloat tbW = tabBar.bounds.size.width;
    UIVisualEffectView *best = nil;
    CGFloat bestW = 0.0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:tabBar.subviews];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (NSUInteger i = 0; i < tabBar.subviews.count; i++) [depths addObject:@1];

    NSInteger visited = 0;
    while (queue.count > 0 && visited < 60) {
        UIView *v = queue.firstObject;
        NSInteger d = [depths.firstObject integerValue];
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];
        visited++;

        if (!v.hidden && v.alpha >= 0.05 && [v isKindOfClass:[UIVisualEffectView class]]) {
            CGRect r = v.bounds;
            if (r.size.width >= tbW * 0.55 && r.size.height >= 34.0 && r.size.width > bestW) {
                bestW = r.size.width;
                best = (UIVisualEffectView *)v;
            }
        }
        if (d < 2) {
            for (UIView *sub in v.subviews) {
                [queue addObject:sub];
                [depths addObject:@(d + 1)];
            }
        }
    }
    return best;
}

static UIView *LGFFindSelectionPillView(UIView *tabBar, UIView *chromeView) {
    if (!tabBar) return nil;
    UIView *ivarView = LGFReadSwiftSubviewIvar(tabBar, "$__lazy_storage_$_selectionPill");
    if (ivarView) {
        return ivarView;
    }

    CGFloat tbW = tabBar.bounds.size.width;
    NSMutableArray<UIView *> *roots = [NSMutableArray array];
    if ([chromeView isKindOfClass:[UIVisualEffectView class]]) {
        [roots addObject:((UIVisualEffectView *)chromeView).contentView];
    }
    [roots addObject:tabBar];

    UIView *best = nil;
    NSInteger bestScore = -1;
    for (UIView *root in roots) {
        for (UIView *sub in root.subviews) {
            if (sub == chromeView) continue;
            if ([sub isKindOfClass:[UIControl class]] ||
                [sub isKindOfClass:[UILabel class]] ||
                [sub isKindOfClass:[UIImageView class]]) continue;
            NSString *cls = NSStringFromClass([sub class]);
            if ((gClsTTKTabBarButton && [sub isKindOfClass:gClsTTKTabBarButton]) ||
                [cls containsString:@"Button"] ||
                [cls containsString:@"Background"] ||
                [cls containsString:@"Blur"] ||
                [cls containsString:@"Separator"]) continue;

            CGRect r = sub.bounds;
            if (r.size.width >= 30.0 && r.size.width <= tbW * 0.48 &&
                r.size.height >= 26.0 && r.size.height <= 76.0 &&
                sub.layer.cornerRadius >= 10.0) {
                NSInteger score = 1;
                if ([cls containsString:@"Pill"] || [cls containsString:@"Selection"]) score += 10;
                if (chromeView && [chromeView isKindOfClass:[UIVisualEffectView class]] &&
                    sub.superview == ((UIVisualEffectView *)chromeView).contentView) {
                    score += 5;
                }
                if (score > bestScore) {
                    bestScore = score;
                    best = sub;
                }
            }
        }
    }
    return best;
}

static void LGFCaptureGTokGlassSnapshot(UIView *tabBar) {
    if (!tabBar) return;
    UIView *srcChrome = LGFFindLiquidGlassChromeView(tabBar);
    if (![srcChrome isKindOfClass:[UIVisualEffectView class]]) return;
    UIVisualEffectView *srcGlass = (UIVisualEffectView *)srcChrome;

    if (srcGlass.effect) {
        gCachedGTokEffect = [srcGlass.effect conformsToProtocol:@protocol(NSCopying)]
            ? [srcGlass.effect copy]
            : srcGlass.effect;
    }
    gCachedGTokInterfaceStyle = srcGlass.overrideUserInterfaceStyle;
    gCachedGTokGlassBgColor = srcGlass.backgroundColor;
    gCachedGTokContentBgColor = srcGlass.contentView.backgroundColor;
    gCachedGTokCornerRadius = srcGlass.layer.cornerRadius;
    gCachedGTokCornerCurve = srcGlass.layer.cornerCurve;
    gCachedGTokShadowOpacity = srcGlass.layer.shadowOpacity;
    gCachedGTokShadowRadius = srcGlass.layer.shadowRadius;
    gCachedGTokShadowOffset = srcGlass.layer.shadowOffset;
    gCachedGTokShadowColor = srcGlass.layer.shadowColor ? [UIColor colorWithCGColor:srcGlass.layer.shadowColor] : nil;

    UIView *pill = LGFFindSelectionPillView(tabBar, srcGlass);
    if (pill) {
        gCachedGTokPillBgColor = pill.backgroundColor;
    }
    gHasCachedGTokGlass = YES;
}

static void LGFApplyGlassPropertiesToEffectView(UIVisualEffectView *dstGlass, UIVisualEffectView *srcGlass) {
    if (!dstGlass) return;
    if (srcGlass) {
        if (srcGlass.effect) {
            dstGlass.effect = [srcGlass.effect conformsToProtocol:@protocol(NSCopying)]
                ? [srcGlass.effect copy]
                : srcGlass.effect;
        }
        dstGlass.overrideUserInterfaceStyle = srcGlass.overrideUserInterfaceStyle;
        dstGlass.backgroundColor = srcGlass.backgroundColor;
        dstGlass.contentView.backgroundColor = srcGlass.contentView.backgroundColor;
        dstGlass.layer.cornerRadius = srcGlass.layer.cornerRadius;
        dstGlass.layer.cornerCurve = srcGlass.layer.cornerCurve;
        dstGlass.layer.shadowOpacity = srcGlass.layer.shadowOpacity;
        dstGlass.layer.shadowRadius = srcGlass.layer.shadowRadius;
        dstGlass.layer.shadowOffset = srcGlass.layer.shadowOffset;
        dstGlass.layer.shadowColor = srcGlass.layer.shadowColor;
        if (srcGlass.layer.shadowPath) {
            dstGlass.layer.shadowPath = srcGlass.layer.shadowPath;
        }
    } else if (gHasCachedGTokGlass) {
        if (gCachedGTokEffect) {
            dstGlass.effect = [gCachedGTokEffect conformsToProtocol:@protocol(NSCopying)]
                ? [gCachedGTokEffect copy]
                : gCachedGTokEffect;
        }
        dstGlass.overrideUserInterfaceStyle = gCachedGTokInterfaceStyle;
        if (gCachedGTokGlassBgColor) dstGlass.backgroundColor = gCachedGTokGlassBgColor;
        if (gCachedGTokContentBgColor) dstGlass.contentView.backgroundColor = gCachedGTokContentBgColor;
        if (gCachedGTokCornerRadius >= 0.0) dstGlass.layer.cornerRadius = gCachedGTokCornerRadius;
        if (gCachedGTokCornerCurve) dstGlass.layer.cornerCurve = gCachedGTokCornerCurve;
        if (gCachedGTokShadowOpacity >= 0.0f) dstGlass.layer.shadowOpacity = gCachedGTokShadowOpacity;
        if (gCachedGTokShadowRadius >= 0.0) dstGlass.layer.shadowRadius = gCachedGTokShadowRadius;
        dstGlass.layer.shadowOffset = gCachedGTokShadowOffset;
        if (gCachedGTokShadowColor) dstGlass.layer.shadowColor = gCachedGTokShadowColor.CGColor;
    }
}

static void LGFCloneGTokGlassFromTabBar(UIView *tabBar, UIView *targetRoot) {
    if (!targetRoot) return;
    UIView *srcChrome = tabBar ? LGFFindLiquidGlassChromeView(tabBar) : nil;
    UIVisualEffectView *srcGlass = [srcChrome isKindOfClass:[UIVisualEffectView class]]
        ? (UIVisualEffectView *)srcChrome
        : nil;
    UIView *srcPill = tabBar ? LGFFindSelectionPillView(tabBar, srcGlass) : nil;
    CGFloat minGlassW = tabBar ? (tabBar.bounds.size.width * 0.45) : 140.0;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:targetRoot];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 80) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if ([v isKindOfClass:[UIVisualEffectView class]] && v.bounds.size.width >= minGlassW) {
            LGFApplyGlassPropertiesToEffectView((UIVisualEffectView *)v, srcGlass);
        }

        NSString *cls = NSStringFromClass([v class]);
        if ([cls containsString:@"Pill"] || [cls containsString:@"Selection"]) {
            UIColor *pillBg = srcPill ? srcPill.backgroundColor : gCachedGTokPillBgColor;
            if (pillBg) v.backgroundColor = pillBg;
        }

        if (!LGFIsProtectedTabGlassView(v)) {
            if ([cls rangeOfString:@"TabBarBackground"].location != NSNotFound ||
                (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
                [cls isEqualToString:@"TTKTabBarBlurView"] ||
                [cls containsString:@"Separator"] ||
                [cls containsString:@"GradientView"]) {
                v.hidden = YES;
            } else if (![v isKindOfClass:[UIVisualEffectView class]] && v.backgroundColor) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if ([v.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                    if (a > 0.05 && r < 0.12 && g < 0.12 && b < 0.12 && v.bounds.size.width >= minGlassW) {
                        v.backgroundColor = [UIColor clearColor];
                    }
                }
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }
}

static BOOL LGFIsPlusOrShootButton(UIView *btn) {
    if (!btn) return NO;
    NSString *cls = NSStringFromClass([btn class]);
    if ([cls containsString:@"Plus"] || [cls containsString:@"Shoot"] || [cls containsString:@"Publish"]) {
        return YES;
    }
    NSString *aid = btn.accessibilityIdentifier ?: @"";
    NSString *albl = btn.accessibilityLabel ?: @"";
    if ([aid localizedCaseInsensitiveContainsString:@"plus"] ||
        [aid localizedCaseInsensitiveContainsString:@"shoot"] ||
        [aid localizedCaseInsensitiveContainsString:@"create"] ||
        [albl localizedCaseInsensitiveContainsString:@"create"] ||
        [albl localizedCaseInsensitiveContainsString:@"создать"]) {
        return YES;
    }
    return NO;
}

static NSArray<UIView *> *LGFCollectTabBarButtons(UIView *tabBar) {
    if (!tabBar) return @[];
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];

    SEL buttonsSel = NSSelectorFromString(@"buttons");
    if ([tabBar respondsToSelector:buttonsSel]) {
        id arr = ((id (*)(id, SEL))objc_msgSend)(tabBar, buttonsSel);
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:[UIView class]]) {
                    UIView *bv = (UIView *)item;
                    if (!bv.hidden && bv.alpha >= 0.05 && bv.bounds.size.width > 1.0) {
                        NSValue *k = [NSValue valueWithPointer:(__bridge const void *)bv];
                        if (![seen containsObject:k]) {
                            [seen addObject:k];
                            [buttons addObject:bv];
                        }
                    }
                }
            }
        }
    }

    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    NSMutableArray<UIView *> *roots = [NSMutableArray arrayWithObject:tabBar];
    if ([glassView isKindOfClass:[UIVisualEffectView class]]) {
        [roots addObject:((UIVisualEffectView *)glassView).contentView];
    }
    for (UIView *root in roots) {
        for (UIView *sub in root.subviews) {
            if (sub.hidden || sub.alpha < 0.05 || sub.bounds.size.width <= 1.0) continue;
            NSString *cls = NSStringFromClass([sub class]);
            BOOL isBtn = (gClsTTKTabBarButton && [sub isKindOfClass:gClsTTKTabBarButton]) ||
                         LGFIsPlusOrShootButton(sub) ||
                         ([cls containsString:@"TabBarButton"] && ![cls containsString:@"ContentView"]);
            if (isBtn) {
                NSValue *k = [NSValue valueWithPointer:(__bridge const void *)sub];
                if (![seen containsObject:k]) {
                    [seen addObject:k];
                    [buttons addObject:sub];
                }
            }
        }
    }
    return buttons;
}

static UIView *LGFFindProfileTabButton(UIView *tabBar) {
    if (!tabBar) return nil;
    NSArray<UIView *> *buttons = LGFCollectTabBarButtons(tabBar);
    if (buttons.count == 0) return nil;

    NSInteger profileType = NSNotFound;
    id profileItem = nil;
    if (gClsTTKTabBarProfileItem) {
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if ([gClsTTKTabBarProfileItem respondsToSelector:sharedSel]) {
            profileItem = ((id (*)(Class, SEL))objc_msgSend)(gClsTTKTabBarProfileItem, sharedSel);
        }
        SEL itemTypeSel = NSSelectorFromString(@"itemType");
        if (profileItem && [profileItem respondsToSelector:itemTypeSel]) {
            profileType = ((NSInteger (*)(id, SEL))objc_msgSend)(profileItem, itemTypeSel);
        }
    }

    if (profileType != NSNotFound) {
        SEL typeSel = NSSelectorFromString(@"type");
        for (UIView *btn in buttons) {
            if ([btn respondsToSelector:typeSel]) {
                NSInteger t = ((NSInteger (*)(id, SEL))objc_msgSend)(btn, typeSel);
                if (t == profileType) return btn;
            }
        }
    }

    for (UIView *btn in buttons) {
        NSString *aid = btn.accessibilityIdentifier ?: @"";
        NSString *albl = btn.accessibilityLabel ?: @"";
        if ([aid localizedCaseInsensitiveContainsString:@"profile"] ||
            [albl localizedCaseInsensitiveContainsString:@"profile"] ||
            [albl localizedCaseInsensitiveContainsString:@"профил"]) {
            return btn;
        }
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:btn];
        NSInteger visited = 0;
        while (stack.count > 0 && visited < 24) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            visited++;
            if ([v isKindOfClass:[UILabel class]]) {
                NSString *txt = ((UILabel *)v).text ?: @"";
                if ([txt localizedCaseInsensitiveContainsString:@"профил"] ||
                    [txt localizedCaseInsensitiveContainsString:@"profile"] ||
                    [txt isEqualToString:@"Me"]) {
                    return btn;
                }
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }

    UIView *rightmost = nil;
    CGFloat maxX = -CGFLOAT_MAX;
    for (UIView *btn in buttons) {
        if (LGFIsPlusOrShootButton(btn)) continue;
        CGRect r = [btn convertRect:btn.bounds toView:tabBar];
        if (CGRectGetMaxX(r) > maxX) {
            maxX = CGRectGetMaxX(r);
            rightmost = btn;
        }
    }
    return rightmost;
}

static void LGFEnableProfileButtonGestures(UIView *tabBar) {
    UIView *profileBtn = LGFFindProfileTabButton(tabBar);
    if (!profileBtn) return;
    if ([objc_getAssociatedObject(profileBtn, kProfileGesturesConfiguredKey) boolValue]) return;
    objc_setAssociatedObject(profileBtn, kProfileGesturesConfiguredKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    SEL setDoubleSel = NSSelectorFromString(@"setEnableDoubleTap:");
    if ([profileBtn respondsToSelector:setDoubleSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(profileBtn, setDoubleSel, YES);
    }
    SEL addDoubleSel = NSSelectorFromString(@"addDoubleClickGes");
    if ([profileBtn respondsToSelector:addDoubleSel]) {
        ((void (*)(id, SEL))objc_msgSend)(profileBtn, addDoubleSel);
    }
    SEL setLongSel = NSSelectorFromString(@"setIsEnableLongClick:");
    if ([profileBtn respondsToSelector:setLongSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(profileBtn, setLongSel, YES);
    }
}

static void LGFTriggerProfileAccountSwitch(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastProfileDoubleTapTime < 0.55) return;
    gLastProfileDoubleTapTime = now;

    id userService = nil;
    if (gClsTMUserServiceImp && [gClsTMUserServiceImp respondsToSelector:NSSelectorFromString(@"sharedService")]) {
        userService = ((id (*)(Class, SEL))objc_msgSend)(gClsTMUserServiceImp, NSSelectorFromString(@"sharedService"));
    }
    if (!userService && gClsAWEUserService && [gClsAWEUserService respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        userService = ((id (*)(Class, SEL))objc_msgSend)(gClsAWEUserService, NSSelectorFromString(@"sharedInstance"));
    }

    NSUInteger accountCount = 0;
    SEL loginedSel = NSSelectorFromString(@"loginedUsers");
    if (userService && [userService respondsToSelector:loginedSel]) {
        id users = ((id (*)(id, SEL))objc_msgSend)(userService, loginedSel);
        if ([users isKindOfClass:[NSArray class]]) {
            accountCount = ((NSArray *)users).count;
        }
    }

    id profileItem = nil;
    if (gClsTTKTabBarProfileItem && [gClsTTKTabBarProfileItem respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        profileItem = ((id (*)(Class, SEL))objc_msgSend)(gClsTTKTabBarProfileItem, NSSelectorFromString(@"sharedInstance"));
    }

    if (profileItem) {
        SEL dblSel = NSSelectorFromString(@"customHandleDoubleClick");
        SEL longSel = NSSelectorFromString(@"customHandleLongPress");
        SEL inFlightSel = NSSelectorFromString(@"doubleTapSwitchInFlight");

        if (accountCount >= 2 && [profileItem respondsToSelector:dblSel]) {
            ((void (*)(id, SEL))objc_msgSend)(profileItem, dblSel);
            if ([profileItem respondsToSelector:inFlightSel]) {
                BOOL started = ((BOOL (*)(id, SEL))objc_msgSend)(profileItem, inFlightSel);
                if (started) return;
            } else {
                return;
            }
        }
        if ([profileItem respondsToSelector:longSel]) {
            ((void (*)(id, SEL))objc_msgSend)(profileItem, longSel);
            return;
        }
    }

    SEL showSwitchSel = NSSelectorFromString(@"showAccountSwitchPage:");
    if (userService && [userService respondsToSelector:showSwitchSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(userService, showSwitchSel, nil);
    }
}

// ============================================================================
// Orientation-Aware Pixel Sampling (Arbitrary-Height Black Bar Detection)
// ============================================================================

static BOOL LGFMethodReturnStartsWith(id obj, SEL sel, const char *prefix) {
    if (!obj || !sel || !prefix) return NO;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return NO;
    const char *enc = method_getTypeEncoding(m);
    if (!enc) return NO;
    return (strncmp(enc, prefix, strlen(prefix)) == 0);
}

static BOOL LGFAnalyzeLumaRowIsBlack(const uint8_t *samples, NSInteger count, BOOL isVideoRangeYUV) {
    if (!samples || count < 6) return NO;
    // Video-range YUV ('420v') black is Y=16 (compressed black bars up to Y~25).
    // Full-range RGB/YUV ('420f' / CGImage) black is 0 (compressed black bars up to ~16).
    NSInteger blackThresh = isVideoRangeYUV ? 25 : 16;
    NSInteger meanMax = isVideoRangeYUV ? 21 : 11;
    NSInteger brightPeakThresh = isVideoRangeYUV ? 40 : 30;

    NSInteger sum = 0;
    NSInteger darkCount = 0;
    NSInteger brightCount = 0;
    NSInteger minVal = 255;
    NSInteger maxVal = 0;

    for (NSInteger i = 0; i < count; i++) {
        NSInteger y = samples[i];
        sum += y;
        if (y <= blackThresh) darkCount++;
        if (y >= brightPeakThresh) brightCount++;
        if (y < minVal) minVal = y;
        if (y > maxVal) maxVal = y;
    }

    double mean = (double)sum / (double)count;
    double darkFrac = (double)darkCount / (double)count;

    // Real black bar (any height) is uniformly black across the strip — avoid false hits on dark scenes!
    if (darkFrac >= 0.90 && mean <= meanMax && brightCount == 0 && (maxVal - minVal) <= 18) {
        return YES;
    }
    if (darkFrac >= 0.85 && mean <= (meanMax + 2) && brightCount == 0 && (maxVal - minVal) <= 10) {
        return YES;
    }
    return NO;
}

static BOOL LGFSamplePixelBufferBottomIsBlack(LGFCVPixelBufferRef pb,
                                              CGFloat normYStart,
                                              CGFloat normYEnd,
                                              NSInteger rotateType,
                                              BOOL viewIsPortrait) {
    if (!pb || !gCVAvailable) return NO;
    if (gCFGetTypeID(pb) != gCVGetTypeID()) return NO;

    uint32_t fmt = gCVFormat(pb);
    // Strict whitelist of uncompressed 8-bit formats only (420v, 420f, BGRA).
    // Skips 10-bit HDR and Apple hardware-compressed IOSurfaces safely without touching raw memory.
    BOOL is420v = (fmt == 0x34323076);
    BOOL is420f = (fmt == 0x34323066);
    BOOL isBGRA = (fmt == 0x42475241);
    if (!is420v && !is420f && !isBGRA) return NO;

    if (gCVLock(pb, 1 /* kCVPixelBufferLock_ReadOnly */) != 0) return NO;

    BOOL result = NO;
    Boolean planar = gCVIsPlanar(pb);
    BOOL isVideoRangeYUV = is420v;

    size_t bufW = 0, bufH = 0, bpr = 0;
    const uint8_t *base = NULL;

    if (planar) {
        bufW = gCVPlaneWidth(pb, 0);
        bufH = gCVPlaneHeight(pb, 0);
        bpr = gCVPlaneBytesPerRow(pb, 0);
        base = (const uint8_t *)gCVPlaneBaseAddr(pb, 0);
    } else {
        bufW = gCVWidth(pb);
        bufH = gCVHeight(pb);
        bpr = gCVBytesPerRow(pb);
        base = (const uint8_t *)gCVBaseAddr(pb);
    }

    size_t minBpr = (isBGRA && !planar) ? (bufW * 4) : bufW;
    if (base && bufW >= 16 && bufH >= 16 && bpr >= minBpr && bufW <= 8192 && bufH <= 8192) {
        // Normalize rotateType into degrees (0, 90, 180, 270)
        NSInteger rotDeg = 0;
        if (rotateType == 1 || rotateType == 90) rotDeg = 90;
        else if (rotateType == 2 || rotateType == 180) rotDeg = 180;
        else if (rotateType == 3 || rotateType == 270) rotDeg = 270;
        else if (viewIsPortrait && bufW > bufH * 1.15) rotDeg = 90;

        CGFloat y0 = MAX(0.0, MIN(0.998, normYStart));
        CGFloat y1 = MAX(y0, MIN(0.998, normYEnd));
        const int kRows = 3;
        const int kCols = 20;
        uint8_t rowSamples[kRows * kCols];
        int sampleIdx = 0;

        for (int r = 0; r < kRows; r++) {
            CGFloat t = (kRows > 1) ? ((CGFloat)r / (CGFloat)(kRows - 1)) : 0.5;
            CGFloat vy = y0 + (y1 - y0) * t;
            for (int c = 0; c < kCols; c++) {
                CGFloat vx = 0.10 + 0.80 * ((CGFloat)c / (CGFloat)(kCols - 1));
                CGFloat bx = vx, by = vy;
                if (rotDeg == 90) {
                    bx = vy;
                    by = 1.0 - vx;
                } else if (rotDeg == 180) {
                    bx = 1.0 - vx;
                    by = 1.0 - vy;
                } else if (rotDeg == 270) {
                    bx = 1.0 - vy;
                    by = vx;
                }
                size_t px = (size_t)MIN((double)(bufW - 1), MAX(0.0, bx * (double)(bufW - 1)));
                size_t py = (size_t)MIN((double)(bufH - 1), MAX(0.0, by * (double)(bufH - 1)));
                uint8_t luma = 0;
                if (isBGRA && !planar && (px * 4 + 3) < bpr) {
                    const uint8_t *p = base + py * bpr + px * 4;
                    luma = (uint8_t)((p[2] * 77 + p[1] * 150 + p[0] * 29) >> 8);
                } else if (px < bpr) {
                    luma = base[py * bpr + px];
                }
                rowSamples[sampleIdx++] = luma;
            }
        }

        // Check bottom-most row AND combined 3-row strip so even a thin 3-5px black bar is caught!
        BOOL bottomRowBlack = LGFAnalyzeLumaRowIsBlack(&rowSamples[(kRows - 1) * kCols], kCols, isVideoRangeYUV);
        BOOL stripBlack = LGFAnalyzeLumaRowIsBlack(rowSamples, sampleIdx, isVideoRangeYUV);
        result = (bottomRowBlack || stripBlack);
    }

    gCVUnlock(pb, 1);
    return result;
}

static BOOL LGFSampleUIImageBottomIsBlack(UIImage *img, CGFloat normYStart, CGFloat normYEnd) {
    if (!img || !img.CGImage) return NO;
    CGImageRef cg = img.CGImage;
    size_t imgW = CGImageGetWidth(cg);
    size_t imgH = CGImageGetHeight(cg);
    if (imgW < 16 || imgH < 16) return NO;

    CGFloat y0 = MAX(0.0, MIN(0.995, normYStart));
    CGFloat y1 = MAX(y0 + 0.004, MIN(1.0, normYEnd));
    size_t cropY = (size_t)(y0 * (double)imgH);
    size_t cropH = MAX((size_t)2, (size_t)((y1 - y0) * (double)imgH));
    if (cropY + cropH > imgH) cropH = imgH - cropY;
    if (cropH == 0) return NO;

    size_t cropX = (size_t)(0.10 * (double)imgW);
    size_t cropW = MAX((size_t)8, (size_t)(0.80 * (double)imgW));
    if (cropX + cropW > imgW) cropW = imgW - cropX;

    CGRect cropRect = CGRectMake((CGFloat)cropX, (CGFloat)cropY, (CGFloat)cropW, (CGFloat)cropH);
    CGImageRef subImg = CGImageCreateWithImageInRect(cg, cropRect);
    if (!subImg) return NO;

    const size_t sw = 24;
    const size_t sh = 3;
    uint8_t buf[sw * sh];
    memset(buf, 0, sizeof(buf));

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(buf, sw, sh, 8, sw, cs, kCGImageAlphaNone);
    CGColorSpaceRelease(cs);

    BOOL isBlack = NO;
    if (ctx) {
        CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
        CGContextDrawImage(ctx, CGRectMake(0, 0, sw, sh), subImg);
        CGContextRelease(ctx);
        BOOL bottomRow = LGFAnalyzeLumaRowIsBlack(&buf[(sh - 1) * sw], (NSInteger)sw, NO);
        BOOL allRows = LGFAnalyzeLumaRowIsBlack(buf, (NSInteger)(sw * sh), NO);
        isBlack = (bottomRow || allRows);
    }
    CGImageRelease(subImg);
    return isBlack;
}

// ============================================================================
// Per-Cell Bottom Blur Overlay (Completely Decoupled From Hotbar)
// ============================================================================

@interface LGFCellBlurOverlay : NSObject

@property (nonatomic, weak) UIView *player;
@property (nonatomic, weak) UIView *hostCell;
@property (nonatomic, weak) UIView *currentPortalSource;

@property (nonatomic, strong) UIView *hostView;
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

// Pixel-sampling state
@property (nonatomic, assign) BOOL pixelBottomIsBlack;
@property (nonatomic, assign) BOOL hasValidPixelSample;
@property (nonatomic, assign) CFTimeInterval lastPixelSampleTime;
@property (nonatomic, assign) NSInteger pixelSampleMisses;
@property (nonatomic, weak) UIView *lastSampledTTPlayer;
@property (nonatomic, weak) id lastSampledPlayerController;
@property (nonatomic, weak) UIImage *lastSampledImage;
@property (nonatomic, assign) CGSize lastVideoSize;

// Layout cache & comment-raised preservation
@property (nonatomic, assign) BOOL lastLayoutApplied;
@property (nonatomic, assign) BOOL lastHiddenForBlackBottom;
@property (nonatomic, assign) BOOL lastFullScreenBlackBottom;
@property (nonatomic, assign) CGFloat lastFullScreenSeamInParent;
@property (nonatomic, assign) CGRect lastFullScreenHostFrame;
@property (nonatomic, assign) CGRect lastHostFrame;
@property (nonatomic, assign) CGRect lastPlayerFrameInParent;
@property (nonatomic, assign) CGFloat lastSeamInParent;
@property (nonatomic, assign) CGFloat lastCellWinY;
@property (nonatomic, assign) BOOL hasLastCellWinY;
@property (nonatomic, assign) CFTimeInterval lastUnclipCheckTime;

- (instancetype)initWithPlayer:(UIView *)player;
- (void)ensurePortalsForPlayer:(UIView *)player forceRebind:(BOOL)forceRebind;
- (void)resetForReuse;
- (void)detachViews;

@end

@implementation LGFCellBlurOverlay

- (instancetype)initWithPlayer:(UIView *)player {
    self = [super init];
    if (self) {
        _player = player;
        _hostView = [[UIView alloc] initWithFrame:CGRectZero];
        _hostView.clipsToBounds = YES;
        _hostView.userInteractionEnabled = NO;
        _hostView.backgroundColor = [UIColor clearColor];
        _hostView.hidden = YES;

        // 9-stop cubic smoothstep mask: captions/music stay razor-sharp, seam melts invisibly
        _outerMask = [CAGradientLayer layer];
        _outerMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.01].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.04].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.12].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.28].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.52].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.78].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.94].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:1.00].CGColor
        ];
        _outerMask.startPoint = CGPointMake(0.5, 0.0);
        _outerMask.endPoint = CGPointMake(0.5, 1.0);
        _hostView.layer.mask = _outerMask;

        _blurContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _blurContainer.clipsToBounds = YES;
        _blurContainer.userInteractionEnabled = NO;
        _blurContainer.backgroundColor = [UIColor clearColor];
        [_hostView addSubview:_blurContainer];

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
                [filter setValue:@30 forKey:@"inputRadius"];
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
            [_hostView addSubview:_fallbackBlurView];
        }

        // Ultra-subtle matte veil starting cleanly at alpha 0.00 (no dark line, natural Reels glow)
        _matteVeilView = [[UIView alloc] initWithFrame:CGRectZero];
        _matteVeilView.userInteractionEnabled = NO;
        _matteVeilView.backgroundColor = [UIColor clearColor];
        _matteVeilLayer = [CAGradientLayer layer];
        _matteVeilLayer.colors = @[
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.00].CGColor,
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.06].CGColor,
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.18].CGColor,
            (id)[UIColor colorWithRed:0.02 green:0.02 blue:0.03 alpha:0.30].CGColor
        ];
        _matteVeilLayer.startPoint = CGPointMake(0.5, 0.0);
        _matteVeilLayer.endPoint = CGPointMake(0.5, 1.0);
        [_matteVeilView.layer addSublayer:_matteVeilLayer];
        [_hostView addSubview:_matteVeilView];
    }
    return self;
}

- (void)configurePortalObject:(id)obj {
    NSArray<NSString *> *falseSetters = @[
        @"setMatchesPosition:",
        @"setMatchesTransform:",
        @"setMatchesAlpha:",
        @"setHidesSourceView:",
        @"setAllowsHitTesting:",
        @"setAllowsBackdropGroups:"
    ];
    for (NSString *selName in falseSetters) {
        SEL s = NSSelectorFromString(selName);
        if ([obj respondsToSelector:s]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, s, NO);
        }
    }
}

- (void)ensurePortalsForPlayer:(UIView *)player forceRebind:(BOOL)forceRebind {
    if (!player || !player.window) return;
    if ([self.hostView isDescendantOfView:player] || [player isDescendantOfView:self.hostView]) return;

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
        if (forceRebind || self.currentPortalSource != player) {
            SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
            if (self.portalTop && [self.portalTop respondsToSelector:setSrcSel]) {
                if (forceRebind && self.currentPortalSource == player) {
                    ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, nil);
                }
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, player);
            }
            if (self.portalBottom && [self.portalBottom respondsToSelector:setSrcSel]) {
                if (forceRebind && self.currentPortalSource == player) {
                    ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalBottom, setSrcSel, nil);
                }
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
        if (forceRebind || self.currentPortalSource != player) {
            @try {
                if (self.portalTopLayer) {
                    if (forceRebind && self.currentPortalSource == player) {
                        [self.portalTopLayer setValue:nil forKey:@"sourceLayer"];
                    }
                    [self.portalTopLayer setValue:player.layer forKey:@"sourceLayer"];
                }
                if (self.portalBottomLayer) {
                    if (forceRebind && self.currentPortalSource == player) {
                        [self.portalBottomLayer setValue:nil forKey:@"sourceLayer"];
                    }
                    [self.portalBottomLayer setValue:player.layer forKey:@"sourceLayer"];
                }
            } @catch (__unused NSException *e) {}
            self.currentPortalSource = player;
        }
    }
}

- (void)resetForReuse {
    self.pixelBottomIsBlack = NO;
    self.hasValidPixelSample = NO;
    self.lastPixelSampleTime = 0.0;
    self.pixelSampleMisses = 0;
    self.lastSampledTTPlayer = nil;
    self.lastSampledPlayerController = nil;
    self.lastSampledImage = nil;
    self.lastVideoSize = CGSizeZero;
    self.lastLayoutApplied = NO;
    self.lastHiddenForBlackBottom = NO;
    self.lastFullScreenBlackBottom = NO;
    self.lastFullScreenHostFrame = CGRectZero;
    self.lastFullScreenSeamInParent = 0.0;
    self.currentPortalSource = nil;
    self.hasLastCellWinY = NO;
}

- (void)detachViews {
    self.currentPortalSource = nil;
    self.lastLayoutApplied = NO;
    if (self.portalTop) {
        SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
        if ([self.portalTop respondsToSelector:setSrcSel]) {
            ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, nil);
        }
    }
    if (self.portalBottom) {
        SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
        if ([self.portalBottom respondsToSelector:setSrcSel]) {
            ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalBottom, setSrcSel, nil);
        }
    }
    if (self.portalTopLayer) {
        @try { [self.portalTopLayer setValue:nil forKey:@"sourceLayer"]; } @catch (__unused NSException *e) {}
    }
    if (self.portalBottomLayer) {
        @try { [self.portalBottomLayer setValue:nil forKey:@"sourceLayer"]; } @catch (__unused NSException *e) {}
    }
    if (self.hostView.superview) {
        [self.hostView removeFromSuperview];
    }
}

- (void)dealloc {
    UIView *host = _hostView;
    UIView *pTop = _portalTop;
    UIView *pBot = _portalBottom;
    CALayer *pTopL = _portalTopLayer;
    CALayer *pBotL = _portalBottomLayer;
    dispatch_async(dispatch_get_main_queue(), ^{
        SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
        if (pTop && [pTop respondsToSelector:setSrcSel]) {
            ((void (*)(id, SEL, UIView *))objc_msgSend)(pTop, setSrcSel, nil);
        }
        if (pBot && [pBot respondsToSelector:setSrcSel]) {
            ((void (*)(id, SEL, UIView *))objc_msgSend)(pBot, setSrcSel, nil);
        }
        if (pTopL) { @try { [pTopL setValue:nil forKey:@"sourceLayer"]; } @catch (__unused NSException *e) {} }
        if (pBotL) { @try { [pBotL setValue:nil forKey:@"sourceLayer"]; } @catch (__unused NSException *e) {} }
        if (host.superview) {
            [host removeFromSuperview];
        }
    });
}

@end

// ============================================================================
// Main Manager: Per-Cell Blur Sync + Permanent TabBar Chrome Cleanup
// ============================================================================

@interface LGFEdgeBlurManager : NSObject

@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, weak) UIView *cachedTabBar;
@property (nonatomic, assign) CFTimeInterval lastTreeScanTime;
@property (nonatomic, assign) CFTimeInterval lastBgHideTime;
@property (nonatomic, assign) CFTimeInterval lastHighFpsUntil;
@property (nonatomic, assign) CFTimeInterval lastScrollMotionTime;
@property (nonatomic, assign) CFTimeInterval lastCleanupTime;
@property (nonatomic, assign) float currentPreferredFps;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;
- (void)invalidateAllLayouts;
- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar;
- (void)syncNowForTabBar:(UIView *)tabBar;
- (void)boostFpsForSeconds:(CFTimeInterval)seconds;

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
        _lastTreeScanTime = 0.0;
        _lastBgHideTime = 0.0;
        _lastHighFpsUntil = 0.0;
        _lastScrollMotionTime = 0.0;
        _lastCleanupTime = 0.0;
        _currentPreferredFps = 0.0f;
    }
    return self;
}

- (void)start {
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [self setDisplayLinkPreferredFps:60.0f];
    _displayLink.paused = ([UIApplication sharedApplication].applicationState != UIApplicationStateActive);
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)setDisplayLinkPreferredFps:(float)fps {
    if (!_displayLink) return;
    if (fabsf(_currentPreferredFps - fps) < 1.0f) return;
    _currentPreferredFps = fps;
    if (@available(iOS 15.0, *)) {
        float minFps = (fps >= 50.0f) ? 30.0f : 15.0f;
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(minFps, fps, fps);
    } else {
        _displayLink.preferredFramesPerSecond = (NSInteger)fps;
    }
}

- (void)boostFpsForSeconds:(CFTimeInterval)seconds {
    CFTimeInterval target = CACurrentMediaTime() + seconds;
    if (target > self.lastHighFpsUntil) {
        self.lastHighFpsUntil = target;
    }
    [self setDisplayLinkPreferredFps:60.0f];
}

- (void)noteTabBarSeen:(UIView *)tabBar {
    if (!tabBar) return;
    self.cachedTabBar = tabBar;
    [gAllTabBars addObject:tabBar];
}

- (void)invalidateAllLayouts {
    for (UIView *player in gAllPlayers.allObjects) {
        LGFCellBlurOverlay *ov = [gOverlayByPlayer objectForKey:player];
        if (ov) {
            ov.lastLayoutApplied = NO;
            ov.currentPortalSource = nil;
        }
    }
}

- (void)cleanupStaleOverlaysInWindow:(UIWindow *)win {
    NSArray *keys = gOverlayByPlayer.keyEnumerator.allObjects;
    for (UIView *player in keys) {
        if (!player.window || !player.superview || (win && player.window != win)) {
            LGFCellBlurOverlay *ov = [gOverlayByPlayer objectForKey:player];
            if (ov) {
                [ov detachViews];
            }
            [gOverlayByPlayer removeObjectForKey:player];
        }
    }
}

- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar {
    static BOOL sHidingTabBarBgs = NO;
    if (!tabBar || sHidingTabBarBgs) return;
    sHidingTabBarBgs = YES;

    // Keep the floating hotbar completely transparent with ZERO black or colored backing bar!
    tabBar.opaque = NO;
    if (tabBar.backgroundColor && CGColorGetAlpha(tabBar.backgroundColor.CGColor) > 0.005) {
        tabBar.backgroundColor = [UIColor clearColor];
    }

    SEL getFullBarBgSel = NSSelectorFromString(@"liquidGlassFullBarBackgroundEnabled");
    SEL setFullBarBgSel = NSSelectorFromString(@"setLiquidGlassFullBarBackgroundEnabled:");
    if ([tabBar respondsToSelector:setFullBarBgSel]) {
        BOOL isFullBarOn = YES;
        if ([tabBar respondsToSelector:getFullBarBgSel]) {
            isFullBarOn = ((BOOL (*)(id, SEL))objc_msgSend)(tabBar, getFullBarBgSel);
        }
        if (isFullBarOn) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(tabBar, setFullBarBgSel, NO);
        }
    }

    SEL topSepSel = NSSelectorFromString(@"setTabBarTopSeparatorHidden:animated:");
    if ([tabBar respondsToSelector:topSepSel]) {
        ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(tabBar, topSepSel, YES, NO);
    }

    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    UIView *pillView = LGFFindSelectionPillView(tabBar, glassView);

    NSArray<NSString *> *bgViewSelectors = @[@"bgView", @"backgroundView", @"separatorLine", @"gradientView", @"blurView"];
    for (NSString *selName in bgViewSelectors) {
        SEL s = NSSelectorFromString(selName);
        if ([tabBar respondsToSelector:s]) {
            id obj = ((id (*)(id, SEL))objc_msgSend)(tabBar, s);
            if ([obj isKindOfClass:[UIView class]]) {
                UIView *bv = (UIView *)obj;
                BOOL protectsGlass = (bv == glassView || bv == pillView || (glassView && [glassView isDescendantOfView:bv]));
                if (!protectsGlass && !LGFIsProtectedTabGlassView(bv)) {
                    if (!bv.hidden) bv.hidden = YES;
                    if (bv.alpha > 0.0) bv.alpha = 0.0;
                }
            }
        }
    }

    UIView *ivarBg = LGFReadSwiftSubviewIvar(tabBar, "$__lazy_storage_$_bgView");
    if (ivarBg && ivarBg != glassView && (!glassView || ![glassView isDescendantOfView:ivarBg])) {
        ivarBg.hidden = YES;
        ivarBg.alpha = 0.0;
    }
    UIView *ivarSep = LGFReadSwiftSubviewIvar(tabBar, "$__lazy_storage_$_separatorLine");
    if (ivarSep && ivarSep != glassView && (!glassView || ![glassView isDescendantOfView:ivarSep])) {
        ivarSep.hidden = YES;
        ivarSep.alpha = 0.0;
    }

    CGFloat tbW = tabBar.bounds.size.width;
    CGFloat tbH = tabBar.bounds.size.height;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:tabBar.subviews];
    NSInteger guard = 0;
    while (stack.count > 0 && guard < 140) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        guard++;

        if (v == glassView || v == pillView) continue;
        if (glassView && ([v isDescendantOfView:glassView] || [glassView isDescendantOfView:v])) continue;

        NSString *cls = NSStringFromClass([v class]);
        BOOL isProtected = LGFIsProtectedTabGlassView(v);

        // Hide any extra full-bar UIVisualEffectView outside the floating glass capsule
        if ([v isKindOfClass:[UIVisualEffectView class]]) {
            if (glassView && v.frame.size.width >= tbW * 0.92 && v.frame.size.height >= tbH * 0.65 && !isProtected) {
                if (!v.hidden) v.hidden = YES;
                if (v.alpha > 0.0) v.alpha = 0.0;
            }
            continue;
        }

        BOOL isBgClass = !isProtected && (
            ([cls rangeOfString:@"TabBarBackground"].location != NSNotFound) ||
            ([cls rangeOfString:@"FullBarBackground"].location != NSNotFound) ||
            (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
            [cls isEqualToString:@"TTKTabBarBlurView"] ||
            [cls containsString:@"Separator"] ||
            [cls containsString:@"GradientView"]
        );
        BOOL isHairline = (!isProtected && v.frame.size.height > 0.0 && v.frame.size.height <= 2.5 && v.frame.size.width >= tbW * 0.75);

        if (isBgClass || isHairline) {
            if (!v.hidden) v.hidden = YES;
            if (v.alpha > 0.0) v.alpha = 0.0;
        } else if (!isProtected && v.frame.size.width >= tbW * 0.80 && v.frame.size.height >= tbH * 0.45 && v.backgroundColor) {
            CGFloat a = CGColorGetAlpha(v.backgroundColor.CGColor);
            if (a > 0.02) {
                v.backgroundColor = [UIColor clearColor];
            }
        }

        for (UIView *child in v.subviews) {
            [stack addObject:child];
        }
    }

    UIView *parent = tabBar.superview;
    if (parent) {
        for (UIView *sib in parent.subviews) {
            if (sib == tabBar || sib == glassView || sib == pillView) continue;
            if (LGFIsProtectedTabGlassView(sib)) continue;
            NSString *cls = NSStringFromClass([sib class]);
            if ([cls rangeOfString:@"TabBarBackground"].location != NSNotFound ||
                [cls rangeOfString:@"FullBarBackground"].location != NSNotFound ||
                (gClsTTKTabBarBlurView && [sib isKindOfClass:gClsTTKTabBarBlurView]) ||
                [cls isEqualToString:@"TTKTabBarBlurView"]) {
                if (!sib.hidden) sib.hidden = YES;
                if (sib.alpha > 0.0) sib.alpha = 0.0;
            }
        }
    }
    sHidingTabBarBgs = NO;
}

- (void)searchViewTreeInWindow:(UIWindow *)win {
    if (!win) return;

    UIView *foundTabBar = nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:win];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 700) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (LGFIsFeedProgressBar(v, win)) {
            LGFTrackProgressBar(v);
        }

        if ((gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) ||
            (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView])) {
            [gAllPlayers addObject:v];
        }

        if (!foundTabBar) {
            if ((gClsTTKTabBar && [v isKindOfClass:gClsTTKTabBar]) ||
                [v isKindOfClass:[UITabBar class]]) {
                foundTabBar = v;
            }
        }

        if (v.hidden || v.alpha < 0.05) continue;

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    if (foundTabBar) {
        [self noteTabBarSeen:foundTabBar];
    }
}

- (UIView *)findEnclosingFeedCellForPlayer:(UIView *)player inWindow:(UIWindow *)win {
    CGFloat winH = win.bounds.size.height;
    UIView *cur = player.superview;
    while (cur && cur != win) {
        if ([cur isKindOfClass:[UITableViewCell class]] ||
            [cur isKindOfClass:[UICollectionViewCell class]]) {
            if (cur.bounds.size.height >= winH * 0.50) {
                return cur;
            }
        }
        NSString *cls = NSStringFromClass([cur class]);
        if (([cls containsString:@"FeedViewCell"] || [cls containsString:@"FeedTableViewCell"]) &&
            cur.bounds.size.height >= winH * 0.50) {
            return cur;
        }
        cur = cur.superview;
    }
    return player.superview;
}

- (NSArray<UIView *> *)collectVisibleFeedPlayersInWindow:(UIWindow *)win {
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;
    CGRect visibleBounds = CGRectMake(-winW * 0.25, -winH * 0.40, winW * 1.50, winH * 1.80);

    NSMutableArray<UIView *> *containers = [NSMutableArray array];
    NSMutableArray<UIView *> *fallbacks = [NSMutableArray array];

    for (UIView *v in gAllPlayers.allObjects) {
        if (v.window != win || v.hidden || v.alpha < 0.05) continue;
        CGRect r = [v convertRect:v.bounds toView:win];
        if (r.size.width < winW * 0.55 || r.size.height < winH * 0.18) continue;
        if (!CGRectIntersectsRect(r, visibleBounds)) continue;

        if (gClsTTKFeedPlayerContainer && [v isKindOfClass:gClsTTKFeedPlayerContainer]) {
            [containers addObject:v];
        } else if (gClsAWEVideoPlayerView && [v isKindOfClass:gClsAWEVideoPlayerView]) {
            [fallbacks addObject:v];
        }
    }

    if (containers.count == 0) return fallbacks;

    // Prefer TTKFeedPlayerContainerView, keeping fallback only if not inside an already-selected container
    NSMutableArray<UIView *> *result = [NSMutableArray arrayWithArray:containers];
    for (UIView *fb in fallbacks) {
        BOOL covered = NO;
        for (UIView *c in containers) {
            if (fb == c || [fb isDescendantOfView:c] || [c isDescendantOfView:fb]) {
                covered = YES;
                break;
            }
        }
        if (!covered) [result addObject:fb];
    }
    return result;
}

- (CGRect)detectVideoContentRectForPlayer:(UIView *)player
                           inTargetParent:(UIView *)parent
                                 inWindow:(UIWindow *)win
                          outTTPlayerView:(UIView * __autoreleasing *)outTTPlayer
                             outImageView:(UIImageView * __autoreleasing *)outImgView {
    CGRect playerRectInParent = [player convertRect:player.bounds toView:parent];
    CGRect authoritativeRect = CGRectNull;
    CGFloat authoritativeArea = 0.0;
    CGRect fallbackRenderRect = CGRectNull;
    CGFloat fallbackRenderArea = 0.0;

    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;

    UIView *foundTT = nil;
    UIImageView *foundImg = nil;

    SEL videoAreaSel = NSSelectorFromString(@"videoAreaFrame");
    SEL videoRectSel = NSSelectorFromString(@"videoRect");

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:player];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 40) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (v.hidden || v.alpha < 0.05) continue;

        NSString *cls = NSStringFromClass([v class]);
        if (!foundTT && ((gClsTTPlayerView && [v isKindOfClass:gClsTTPlayerView]) ||
                         [cls containsString:@"TTPlayerView"])) {
            foundTT = v;
        }
        if (!foundImg && [v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image != nil) {
            CGRect ir = [v convertRect:v.bounds toView:win];
            if (ir.size.width >= winW * 0.55 && ir.size.height >= winH * 0.18) {
                foundImg = (UIImageView *)v;
            }
        }

        // 1. Authoritative: videoAreaFrame on TTPlayerView (verified CGRect encoding!)
        if (LGFMethodReturnStartsWith(v, videoAreaSel, "{CGRect")) {
            CGRect va = ((CGRect (*)(id, SEL))objc_msgSend)(v, videoAreaSel);
            if (!CGRectIsEmpty(va) && va.size.width >= winW * 0.45 && va.size.height >= winH * 0.15) {
                CGRect mapped = [v convertRect:va toView:parent];
                CGFloat area = mapped.size.width * mapped.size.height;
                if (area > authoritativeArea) {
                    authoritativeArea = area;
                    authoritativeRect = mapped;
                }
            }
        }

        // 2. Authoritative: AVPlayerLayer videoRect
        if (gClsAVPlayerLayer && [v.layer isKindOfClass:gClsAVPlayerLayer] && [v.layer respondsToSelector:videoRectSel]) {
            CGRect vr = ((CGRect (*)(id, SEL))objc_msgSend)(v.layer, videoRectSel);
            if (!CGRectIsEmpty(vr) && vr.size.width >= winW * 0.45 && vr.size.height >= winH * 0.15) {
                CGRect mapped = [v convertRect:vr toView:parent];
                CGFloat area = mapped.size.width * mapped.size.height;
                if (area > authoritativeArea) {
                    authoritativeArea = area;
                    authoritativeRect = mapped;
                }
            }
        }

        for (CALayer *sublayer in v.layer.sublayers) {
            if (sublayer.hidden || sublayer.opacity < 0.05) continue;
            NSString *lcls = NSStringFromClass([sublayer class]);
            if (gClsAVPlayerLayer && [sublayer isKindOfClass:gClsAVPlayerLayer] && [sublayer respondsToSelector:videoRectSel]) {
                CGRect vr = ((CGRect (*)(id, SEL))objc_msgSend)(sublayer, videoRectSel);
                if (!CGRectIsEmpty(vr) && vr.size.width >= winW * 0.45 && vr.size.height >= winH * 0.15) {
                    CGRect mapped = [sublayer convertRect:vr toLayer:parent.layer];
                    CGFloat area = mapped.size.width * mapped.size.height;
                    if (area > authoritativeArea) {
                        authoritativeArea = area;
                        authoritativeRect = mapped;
                    }
                }
            } else if ([lcls containsString:@"Metal"] || [lcls containsString:@"EAGL"] || [lcls containsString:@"SampleBufferDisplayLayer"]) {
                CGRect mapped = [v.layer convertRect:sublayer.frame toLayer:parent.layer];
                if (mapped.size.width >= winW * 0.45 && mapped.size.height >= winH * 0.15) {
                    CGFloat area = mapped.size.width * mapped.size.height;
                    if (area > fallbackRenderArea) {
                        fallbackRenderArea = area;
                        fallbackRenderRect = mapped;
                    }
                }
            }
        }

        if (v != player && ([cls containsString:@"TTMetalView"] || [cls containsString:@"GLView"])) {
            CGRect vr = [v convertRect:v.bounds toView:parent];
            if (vr.size.width >= winW * 0.45 && vr.size.height >= winH * 0.15) {
                CGFloat area = vr.size.width * vr.size.height;
                if (area > fallbackRenderArea) {
                    fallbackRenderArea = area;
                    fallbackRenderRect = vr;
                }
            }
        }

        for (UIView *sub in v.subviews) {
            [stack addObject:sub];
        }
    }

    if (outTTPlayer) *outTTPlayer = foundTT;
    if (outImgView) *outImgView = foundImg;
    if (!CGRectIsNull(authoritativeRect)) return authoritativeRect;
    if (!CGRectIsNull(fallbackRenderRect)) return fallbackRenderRect;
    return playerRectInParent;
}

- (BOOL)sampleBlackBottomForOverlay:(LGFCellBlurOverlay *)ov
                             player:(UIView *)player
                       ttPlayerView:(UIView *)ttPlayer
                          imageView:(UIImageView *)imgView
                  videoRectInParent:(CGRect)videoRect
                      sampleAnchorY:(CGFloat)seamYInParent
               allowLivePixelBuffer:(BOOL)allowLivePixelBuffer {
    CFTimeInterval now = CACurrentMediaTime();

    // Resolve playerController if present on player or ttPlayer
    id pCtrl = nil;
    SEL ctrlSel = NSSelectorFromString(@"playerController");
    if (ttPlayer && [ttPlayer respondsToSelector:ctrlSel]) {
        pCtrl = ((id (*)(id, SEL))objc_msgSend)(ttPlayer, ctrlSel);
    }
    if (!pCtrl && [player respondsToSelector:ctrlSel]) {
        pCtrl = ((id (*)(id, SEL))objc_msgSend)(player, ctrlSel);
    }

    UIImage *coverImg = imgView ? imgView.image : nil;
    CGSize vSz = videoRect.size;
    BOOL sourceChanged = (ttPlayer != ov.lastSampledTTPlayer ||
                          pCtrl != ov.lastSampledPlayerController ||
                          coverImg != ov.lastSampledImage ||
                          fabs(vSz.width - ov.lastVideoSize.width) > 2.0 ||
                          fabs(vSz.height - ov.lastVideoSize.height) > 2.0);

    if (sourceChanged) {
        ov.hasValidPixelSample = NO;
        ov.pixelBottomIsBlack = NO;
        ov.pixelSampleMisses = 0;
        ov.lastPixelSampleTime = 0.0;
        ov.lastSampledTTPlayer = ttPlayer;
        ov.lastSampledPlayerController = pCtrl;
        ov.lastSampledImage = coverImg;
        ov.lastVideoSize = vSz;
    }

    if (videoRect.size.height < 40.0 || videoRect.size.width < 40.0) {
        return ov.pixelBottomIsBlack;
    }

    // Compute exact normalized Y strip RIGHT ABOVE the dock seam (catches black bars of ANY height!)
    CGFloat seamRelY = (seamYInParent - CGRectGetMinY(videoRect)) / videoRect.size.height;
    CGFloat seamNormEnd = MAX(0.05, MIN(0.996, seamRelY - 0.002));
    CGFloat seamNormStart = MAX(0.02, seamNormEnd - 0.016);

    // Also compute bottom edge strip of the video itself (in case video ends near seam)
    CGFloat endNormStart = 0.980;
    CGFloat endNormEnd = 0.996;
    BOOL checkSecondStrip = (fabs(seamNormEnd - endNormEnd) > 0.03);

    // 1. Always safe & instant (even mid-scroll!): sample cover UIImageView via CoreGraphics
    if (!ov.hasValidPixelSample && coverImg && coverImg.CGImage) {
        NSNumber *cached = objc_getAssociatedObject(coverImg, kImageBlackBottomCacheKey);
        if (cached) {
            ov.hasValidPixelSample = YES;
            ov.pixelBottomIsBlack = [cached boolValue];
            if (!allowLivePixelBuffer) return ov.pixelBottomIsBlack;
        } else {
            BOOL seamBlack = LGFSampleUIImageBottomIsBlack(coverImg, seamNormStart, seamNormEnd);
            BOOL edgeBlack = checkSecondStrip ? LGFSampleUIImageBottomIsBlack(coverImg, endNormStart, endNormEnd) : NO;
            BOOL isBlack = (seamBlack || edgeBlack);
            objc_setAssociatedObject(coverImg, kImageBlackBottomCacheKey, @(isBlack), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ov.hasValidPixelSample = YES;
            ov.pixelBottomIsBlack = isBlack;
            if (!allowLivePixelBuffer) return isBlack;
        }
    }

    // Never call copyPixelBuffer during active scrolling or on incoming/off-center cells!
    if (!allowLivePixelBuffer) {
        return ov.pixelBottomIsBlack;
    }

    // Throttle live pixel sampling (~2.5 Hz once valid, ~6 Hz while waiting for first live frame)
    CFTimeInterval interval = ov.hasValidPixelSample ? 0.40 : 0.16;
    if (now - ov.lastPixelSampleTime < interval) {
        return ov.pixelBottomIsBlack;
    }
    ov.lastPixelSampleTime = now;

    BOOL viewIsPortrait = (videoRect.size.height >= videoRect.size.width);

    // 2. Settled live decoded frame ONLY on real TTPlayerView with opened player & verified CVPixelBuffer return type
    if (gCVAvailable && ttPlayer && ttPlayer.window && gClsTTPlayerView && [ttPlayer isKindOfClass:gClsTTPlayerView]) {
        // Verify internal TTAVPlayer is actually opened and not tearing down
        BOOL playerReady = YES;
        SEL playerSel = NSSelectorFromString(@"player");
        if ([ttPlayer respondsToSelector:playerSel]) {
            id avPlayer = ((id (*)(id, SEL))objc_msgSend)(ttPlayer, playerSel);
            if (!avPlayer) {
                playerReady = NO;
            } else {
                SEL openedSel = NSSelectorFromString(@"isPlayerOpened");
                if ([avPlayer respondsToSelector:openedSel]) {
                    playerReady = ((BOOL (*)(id, SEL))objc_msgSend)(avPlayer, openedSel);
                }
            }
        }

        SEL copySel = NSSelectorFromString(@"copyPixelBuffer");
        if (playerReady && LGFMethodReturnStartsWith(ttPlayer, copySel, "^{__CVBuffer")) {
            LGFCVPixelBufferRef pb = NULL;
            @try {
                pb = ((LGFCVPixelBufferRef (*)(id, SEL))objc_msgSend)(ttPlayer, copySel);
            } @catch (__unused NSException *e) {
                pb = NULL;
            }

            if (pb) {
                BOOL isValidCV = (gCFGetTypeID(pb) == gCVGetTypeID());
                if (isValidCV) {
                    NSInteger rotType = 0;
                    SEL rotSel = NSSelectorFromString(@"rotateType");
                    if (LGFMethodReturnStartsWith(ttPlayer, rotSel, "q") ||
                        LGFMethodReturnStartsWith(ttPlayer, rotSel, "Q") ||
                        LGFMethodReturnStartsWith(ttPlayer, rotSel, "i") ||
                        LGFMethodReturnStartsWith(ttPlayer, rotSel, "I")) {
                        rotType = ((NSInteger (*)(id, SEL))objc_msgSend)(ttPlayer, rotSel);
                    }

                    BOOL seamBlack = LGFSamplePixelBufferBottomIsBlack(pb, seamNormStart, seamNormEnd, rotType, viewIsPortrait);
                    BOOL edgeBlack = checkSecondStrip
                        ? LGFSamplePixelBufferBottomIsBlack(pb, endNormStart, endNormEnd, rotType, viewIsPortrait)
                        : NO;
                    gCVRelease(pb);

                    ov.hasValidPixelSample = YES;
                    ov.pixelSampleMisses = 0;
                    ov.pixelBottomIsBlack = (seamBlack || edgeBlack);
                    return ov.pixelBottomIsBlack;
                }
            }
        }
    }

    ov.pixelSampleMisses++;
    return ov.pixelBottomIsBlack;
}

- (void)hideTikTokBuiltInCellBottomViewsInCell:(UIView *)cell {
    if (!cell) return;
    for (UIView *sub in cell.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"BottomBlur"] ||
            [cls containsString:@"BottomMirror"] ||
            [cls containsString:@"SmallDeviceBottom"]) {
            if (!sub.hidden) sub.hidden = YES;
        }
    }
}

- (void)updateOverlay:(LGFCellBlurOverlay *)ov
            forPlayer:(UIView *)player
                 cell:(UIView *)cell
               tabBar:(UIView *)tabBar
             inWindow:(UIWindow *)win
            edgeInWin:(CGFloat)edgeInWin
        didMoveScroll:(BOOL *)didMoveOut {
    UIView *parent = player.superview;
    if (!parent || !player.window || player.window != win) return;

    ov.hostCell = cell;
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;

    CGRect cellRectInWin = cell ? [cell convertRect:cell.bounds toView:win] : [parent convertRect:parent.bounds toView:win];
    CFTimeInterval now = CACurrentMediaTime();
    BOOL cellMoved = NO;
    if (ov.hasLastCellWinY && fabs(cellRectInWin.origin.y - ov.lastCellWinY) > 0.4) {
        cellMoved = YES;
        self.lastScrollMotionTime = now;
        if (didMoveOut) *didMoveOut = YES;
    }
    ov.lastCellWinY = cellRectInWin.origin.y;
    ov.hasLastCellWinY = YES;

    if (now - ov.lastUnclipCheckTime >= 0.8) {
        ov.lastUnclipCheckTime = now;
        // CRITICAL: Unclip player.superview and ancestors up to (but NOT including) cell,
        // because TikTok clips player wrappers right at the top of the dock (~760pt)!
        UIView *anc = parent;
        while (anc && anc != cell && anc != win) {
            if (anc.clipsToBounds) anc.clipsToBounds = NO;
            if (anc.layer.masksToBounds) anc.layer.masksToBounds = NO;
            anc = anc.superview;
        }
        [self hideTikTokBuiltInCellBottomViewsInCell:cell];
    }

    // Convert edgeInWin into parent's coordinate system so the blur moves 1:1 with the cell!
    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    CGRect playerRectInParent = [player convertRect:player.bounds toView:parent];
    if (playerRectInParent.size.width < 80.0 || playerRectInParent.size.height < 80.0) return;

    UIView *ttPlayer = nil;
    UIImageView *imgView = nil;
    CGRect videoRectInParent = [self detectVideoContentRectForPlayer:player
                                                      inTargetParent:parent
                                                            inWindow:win
                                                     outTTPlayerView:&ttPlayer
                                                        outImageView:&imgView];

    // Map settled dock top edge from cell/screen into parent's local Y
    CGFloat cellTopInParent = cell ? CGRectGetMinY([cell convertRect:cell.bounds toView:parent]) : 0.0;
    CGFloat cellBottomInParent = cell ? CGRectGetMaxY([cell convertRect:cell.bounds toView:parent]) : winH;
    CGFloat dockSeamInParent = cellTopInParent + edgeInWin;

    // Anchor seam right at the actual bottom of the video (eliminates any black gap between video & dock!)
    CGFloat playerBottomInParent = CGRectGetMaxY(playerRectInParent);
    CGFloat videoBottomInParent = CGRectGetMaxY(videoRectInParent);
    CGFloat actualVideoBottom = MIN(playerBottomInParent, videoBottomInParent);
    CGFloat seamInParent = MIN(actualVideoBottom, dockSeamInParent);

    // Detect whether player is currently raised/shrunk by Comments panel (NOT a black-bottom video!)
    BOOL isPlayerRaisedForComments = (playerRectInWin.size.height < winH * 0.65 &&
                                      playerRectInWin.origin.y < 50.0 &&
                                      !CGRectIsEmpty(ov.lastFullScreenHostFrame));

    BOOL isCenteredActiveCell = (!cellMoved &&
                                 fabs(cellRectInWin.origin.y) <= 8.0 &&
                                 (now - self.lastScrollMotionTime >= 0.35) &&
                                 (now - gLastTouchMoveTime >= 0.25));

    BOOL isBlackBottom = NO;
    if (isPlayerRaisedForComments) {
        isBlackBottom = ov.lastFullScreenBlackBottom;
        seamInParent = ov.lastFullScreenSeamInParent;
    } else {
        // 1. Geometry check:
        //    - Letterboxed video inside player (video ends > 3pt above player bottom), OR
        //    - Short video ending far above dock (> 36pt above dock top)
        BOOL letterboxInsidePlayer = (videoBottomInParent < playerBottomInParent - 3.0);
        BOOL shortAboveDock = (actualVideoBottom < dockSeamInParent - 36.0);
        BOOL geometryGapBlack = (letterboxInsidePlayer || shortAboveDock);

        // 2. Pixel check: cover UIImageView anytime; live TTPlayerView.copyPixelBuffer ONLY when settled & centered!
        BOOL pixelBlack = NO;
        if (!geometryGapBlack) {
            pixelBlack = [self sampleBlackBottomForOverlay:ov
                                                    player:player
                                              ttPlayerView:ttPlayer
                                                 imageView:imgView
                                         videoRectInParent:videoRectInParent
                                             sampleAnchorY:seamInParent
                                      allowLivePixelBuffer:isCenteredActiveCell];
        }
        isBlackBottom = (geometryGapBlack || pixelBlack);
        ov.lastFullScreenBlackBottom = isBlackBottom;
    }

    // Tight 8pt feather right at the video's bottom edge:
    // keeps video & description 100% sharp (does NOT encroach onto the video!) while melting the seam invisibly.
    CGFloat overlap = 8.0;
    CGFloat hostTopY = MAX(cellTopInParent, seamInParent - overlap);
    CGFloat hostBottomY = MAX(hostTopY + 1.0, MAX(cellBottomInParent, cellTopInParent + winH));
    CGFloat totalH = MAX(1.0, hostBottomY - hostTopY);
    CGFloat hostX = cell ? CGRectGetMinX([cell convertRect:cell.bounds toView:parent]) : 0.0;
    CGFloat hostW = cell ? CGRectGetWidth([cell convertRect:cell.bounds toView:parent]) : winW;
    CGRect hostFrame = isPlayerRaisedForComments
        ? ov.lastFullScreenHostFrame
        : CGRectMake(hostX, hostTopY, hostW, totalH);

    if (!isPlayerRaisedForComments) {
        ov.lastFullScreenHostFrame = hostFrame;
        ov.lastFullScreenSeamInParent = seamInParent;
    }

    BOOL expectedHidden = isBlackBottom;
    if (ov.lastLayoutApplied &&
        ov.currentPortalSource == player &&
        ov.hostView.superview == parent &&
        ov.hostView.hidden == expectedHidden &&
        expectedHidden == ov.lastHiddenForBlackBottom &&
        CGRectEqualToRect(hostFrame, ov.lastHostFrame) &&
        CGRectEqualToRect(playerRectInParent, ov.lastPlayerFrameInParent) &&
        fabs(seamInParent - ov.lastSeamInParent) < 0.25) {
        return;
    }

    BOOL wasHidden = ov.hostView.hidden;

    ov.lastHostFrame = hostFrame;
    ov.lastPlayerFrameInParent = playerRectInParent;
    ov.lastSeamInParent = seamInParent;
    ov.lastHiddenForBlackBottom = expectedHidden;
    ov.lastLayoutApplied = YES;

    if (isBlackBottom) {
        if (!ov.hostView.hidden) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            ov.hostView.hidden = YES;
            [CATransaction commit];
        }
        return;
    }

    [ov ensurePortalsForPlayer:player forceRebind:(wasHidden || ov.currentPortalSource != player)];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // Insert hostView directly ABOVE player inside the video cell (strictly verifying player.superview == parent!)
    if (player.superview != parent) {
        [CATransaction commit];
        return;
    }
    if (ov.hostView.superview != parent) {
        [parent insertSubview:ov.hostView aboveSubview:player];
    } else {
        NSUInteger pIdx = [parent.subviews indexOfObject:player];
        NSUInteger hIdx = [parent.subviews indexOfObject:ov.hostView];
        if (pIdx != NSNotFound && hIdx != NSNotFound && hIdx < pIdx) {
            [parent insertSubview:ov.hostView aboveSubview:player];
        }
    }

    ov.hostView.frame = hostFrame;
    ov.hostView.alpha = 1.0;
    ov.hostView.hidden = NO;

    CGFloat actualHostTopY = hostFrame.origin.y;
    CGFloat actualTotalH = MAX(1.0, hostFrame.size.height);
    CGFloat actualOverlap = MAX(1.0, seamInParent - actualHostTopY);
    CGFloat ovRatio = MIN(0.92, actualOverlap / actualTotalH);

    ov.outerMask.frame = ov.hostView.bounds;
    ov.outerMask.locations = @[
        @0.0,
        @(0.12 * ovRatio),
        @(0.26 * ovRatio),
        @(0.42 * ovRatio),
        @(0.58 * ovRatio),
        @(0.72 * ovRatio),
        @(0.84 * ovRatio),
        @(0.92 * ovRatio),
        @(0.96 * ovRatio),
        @1.0
    ];

    ov.blurContainer.frame = ov.hostView.bounds;
    if (ov.fallbackBlurView) {
        ov.fallbackBlurView.frame = ov.hostView.bounds;
    }

    ov.matteVeilView.frame = ov.hostView.bounds;
    ov.matteVeilLayer.frame = ov.matteVeilView.bounds;
    ov.matteVeilLayer.locations = @[
        @0.0,
        @(0.60 * ovRatio),
        @(MIN(0.95, 1.15 * ovRatio)),
        @1.0
    ];

    // Natural 1:1 mirrored portal continuation (NO -2.6x stretching, NO blackSkirtView!)
    CGFloat py = playerRectInParent.origin.y;
    CGFloat playerW = playerRectInParent.size.width;
    CGFloat playerH = playerRectInParent.size.height;
    CGFloat pMaxY = MIN(py + playerH, CGRectGetMaxY(videoRectInParent));
    CGFloat playerMidX = CGRectGetMidX(playerRectInParent) - hostFrame.origin.x;
    CGFloat realBottomInHost = MIN(actualTotalH, MAX(0.0, pMaxY - actualHostTopY));

    ov.realClip.frame = CGRectMake(0.0, 0.0, hostFrame.size.width, realBottomInHost);
    CGFloat mirrorY = MAX(0.0, realBottomInHost - 1.0);
    ov.mirrorClip.frame = CGRectMake(0.0, mirrorY, hostFrame.size.width, MAX(0.0, actualTotalH - mirrorY));

    CGFloat topCenterY = (py - actualHostTopY) + playerH * 0.5;
    if (ov.portalTop) {
        ov.portalTop.transform = CGAffineTransformIdentity;
        ov.portalTop.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        ov.portalTop.center = CGPointMake(playerMidX, topCenterY);
    } else if (ov.portalTopLayer) {
        ov.portalTopLayer.transform = CATransform3DIdentity;
        ov.portalTopLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        ov.portalTopLayer.position = CGPointMake(playerMidX, topCenterY);
    }

    CGFloat effectiveH = MAX(1.0, pMaxY - py);
    CGFloat mirrorCenterY = effectiveH - playerH * 0.5 - 1.0;
    if (ov.portalBottom) {
        ov.portalBottom.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        ov.portalBottom.center = CGPointMake(playerMidX, mirrorCenterY);
        ov.portalBottom.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else if (ov.portalBottomLayer) {
        ov.portalBottomLayer.bounds = CGRectMake(0.0, 0.0, playerW, playerH);
        ov.portalBottomLayer.position = CGPointMake(playerMidX, mirrorCenterY);
        ov.portalBottomLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    [CATransaction commit];
}

- (void)syncNowForTabBar:(UIView *)tabBar {
    UIWindow *win = (tabBar && tabBar.window) ? tabBar.window : LGFKeyWindow();
    if (!win) return;

    if (tabBar) {
        [self noteTabBarSeen:tabBar];
        [self hideTikTokTabBarBackgrounds:tabBar];
        LGFEnableProfileButtonGestures(tabBar);
        if (!tabBar.hidden && tabBar.alpha >= 0.05) {
            CGRect tbRect = [tabBar convertRect:tabBar.bounds toView:win];
            CGFloat tbTop = CGRectGetMinY(tbRect);
            CGFloat winH = win.bounds.size.height;
            if (tbTop > winH * 0.55 && tbTop < winH - 10.0) {
                gSettledEdge = tbTop;
            }
        }
    }

    CGFloat winH = win.bounds.size.height;
    CGFloat edgeInWin = (gSettledEdge > 100.0 && gSettledEdge < winH - 10.0) ? gSettledEdge : (winH - 84.0);
    NSArray<UIView *> *players = [self collectVisibleFeedPlayersInWindow:win];

    BOOL didMove = NO;
    for (UIView *player in players) {
        UIView *cell = [self findEnclosingFeedCellForPlayer:player inWindow:win];
        LGFCellBlurOverlay *ov = [gOverlayByPlayer objectForKey:player];
        if (!ov) {
            ov = [[LGFCellBlurOverlay alloc] initWithPlayer:player];
            [gOverlayByPlayer setObject:ov forKey:player];
        }
        [self updateOverlay:ov
                  forPlayer:player
                       cell:cell
                     tabBar:tabBar
                   inWindow:win
                  edgeInWin:edgeInWin
              didMoveScroll:&didMove];
    }
    if (didMove) {
        [self boostFpsForSeconds:0.6];
    }
}

- (void)tick {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        [self setDisplayLinkPreferredFps:15.0f];
        return;
    }

    UIWindow *win = LGFKeyWindow();
    if (!win) return;

    CFTimeInterval now = CACurrentMediaTime();
    if ((!self.cachedTabBar || self.cachedTabBar.window != win) && (now - self.lastTreeScanTime >= 0.8)) {
        self.lastTreeScanTime = now;
        [self searchViewTreeInWindow:win];
    } else if (gAllPlayers.count == 0 && (now - self.lastTreeScanTime >= 0.9)) {
        self.lastTreeScanTime = now;
        [self searchViewTreeInWindow:win];
    }

    UIView *tabBar = self.cachedTabBar;
    if (tabBar && tabBar.window == win) {
        if (now - self.lastBgHideTime >= 0.7) {
            self.lastBgHideTime = now;
            [self hideTikTokTabBarBackgrounds:tabBar];
            LGFEnableProfileButtonGestures(tabBar);
        }
    }

    if (now - self.lastCleanupTime >= 1.2) {
        self.lastCleanupTime = now;
        [self cleanupStaleOverlaysInWindow:win];
    }

    // Notice: NEVER hide per-cell LGFCellBlurOverlays when tabBar hides (Comments, Settings, Profile)!
    // Each overlay lives inside its own video cell below modals/sheets/pushed VCs, so keeping it
    // live guarantees zero black flashes during open/close/swipe-back!
    [self syncNowForTabBar:tabBar];

    if (now < self.lastHighFpsUntil) {
        [self setDisplayLinkPreferredFps:60.0f];
    } else {
        [self setDisplayLinkPreferredFps:30.0f];
    }
}

@end

// ============================================================================
// GTok Glass Enforcement (100% Native Hotbar Size & Button Layout)
// ============================================================================

static void LGFEnforceGTokGlassStyle(UIView *tabBar) {
    if (!tabBar || gApplyingGTokStyle) return;
    gApplyingGTokStyle = YES;
    LGFResolveGTokSymbols();

    if (gGTokOrganizerLayout) {
        gGTokOrganizerLayout(tabBar);
    }
    if (gGTokGlassApply) {
        gGTokGlassApply(tabBar);
    }

    // If GTok skipped applying (e.g. cached hash or mid-transition reset), ensure glass matches cached snapshot
    UIView *chrome = LGFFindLiquidGlassChromeView(tabBar);
    if ([chrome isKindOfClass:[UIVisualEffectView class]]) {
        UIVisualEffectView *gv = (UIVisualEffectView *)chrome;
        if (gHasCachedGTokGlass && gCachedGTokEffect && gv.effect == nil) {
            LGFApplyGlassPropertiesToEffectView(gv, nil);
        }
        LGFCaptureGTokGlassSnapshot(tabBar);
    }

    gApplyingGTokStyle = NO;
}

static void LGFScheduleDeferredGTokEnforce(UIView *tabBar) {
    if (!tabBar) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastDeferredGTokTime < 0.03) return;
    gLastDeferredGTokTime = now;

    __weak UIView *weakTabBar = tabBar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *tb = weakTabBar;
        if (!tb || !tb.window) return;
        LGFEnforceGTokGlassStyle(tb);
        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *tb = weakTabBar;
        if (!tb || !tb.window) return;
        LGFEnforceGTokGlassStyle(tb);
        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
    });
}

// ============================================================================
// Notification Listener (App Lifecycle + TikTok Native Scrubbing)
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
    [nc addObserver:self selector:@selector(onBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(onEnterBg:) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(onEnterBg:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(onScrubStart:) name:@"TTKFeedProgressSliderTouchWillStart" object:nil];
    [nc addObserver:self selector:@selector(onScrubStart:) name:@"TTKFeedProgressSliderTouchBegan" object:nil];
    [nc addObserver:self selector:@selector(onSlidingStatusChanged:) name:@"TTKAutoScrollCellProgressBarSlidingStatusChanged" object:nil];
}

- (void)onBecomeActive:(NSNotification *)note {
    LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
    if (mgr.displayLink) mgr.displayLink.paused = NO;
    [mgr invalidateAllLayouts];
    [mgr boostFpsForSeconds:1.0];
}

- (void)onEnterBg:(NSNotification *)note {
    LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
    if (mgr.displayLink) mgr.displayLink.paused = YES;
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
    if (!cls || !sel || !postHook || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj) {
            if (origIMP) ((void (*)(id, SEL))origIMP)(selfObj, sel);
            copiedHook(selfObj);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "v@:";
        id block = ^(__unsafe_unretained id selfObj) {
            struct objc_super sup = { selfObj, superCls };
            ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            copiedHook(selfObj);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolMethod(Class cls, SEL sel, void (^postHook)(id selfObj, BOOL arg)) {
    if (!cls || !sel || !postHook || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, BOOL) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, BOOL arg) {
            if (origIMP) ((void (*)(id, SEL, BOOL))origIMP)(selfObj, sel, arg);
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "v@:B";
        id block = ^(__unsafe_unretained id selfObj, BOOL arg) {
            struct objc_super sup = { selfObj, superCls };
            ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, sel, arg);
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookDoubleMethod(Class cls, SEL sel, void (^postHook)(id selfObj, CGFloat arg)) {
    if (!cls || !sel || !postHook || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, CGFloat) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, CGFloat arg) {
            if (origIMP) ((void (*)(id, SEL, CGFloat))origIMP)(selfObj, sel, arg);
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "v@:d";
        id block = ^(__unsafe_unretained id selfObj, CGFloat arg) {
            struct objc_super sup = { selfObj, superCls };
            ((void (*)(struct objc_super *, SEL, CGFloat))objc_msgSendSuper)(&sup, sel, arg);
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookIntMethod(Class cls, SEL sel, void (^postHook)(id selfObj, NSInteger arg)) {
    if (!cls || !sel || !postHook || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, NSInteger) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, NSInteger arg) {
            if (origIMP) ((void (*)(id, SEL, NSInteger))origIMP)(selfObj, sel, arg);
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "v@:q";
        id block = ^(__unsafe_unretained id selfObj, NSInteger arg) {
            struct objc_super sup = { selfObj, superCls };
            ((void (*)(struct objc_super *, SEL, NSInteger))objc_msgSendSuper)(&sup, sel, arg);
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjArgMethod(Class cls, SEL sel, void (^postHook)(id selfObj, id arg)) {
    if (!cls || !sel || !postHook || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedHook)(id, id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^(__unsafe_unretained id selfObj, __unsafe_unretained id arg) {
            if (origIMP) ((void (*)(id, SEL, id))origIMP)(selfObj, sel, arg);
            copiedHook(selfObj, arg);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "v@:@";
        id block = ^(__unsafe_unretained id selfObj, __unsafe_unretained id arg) {
            struct objc_super sup = { selfObj, superCls };
            ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&sup, sel, arg);
            copiedHook(selfObj, arg);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjectMethod(Class cls, SEL sel, id (^wrapper)(id selfObj, id origRet)) {
    if (!cls || !sel || !wrapper || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    id (^copiedWrapper)(id, id) = [wrapper copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^id(__unsafe_unretained id selfObj) {
            id origRet = origIMP ? ((id (*)(id, SEL))origIMP)(selfObj, sel) : nil;
            return copiedWrapper(selfObj, origRet);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "@@:";
        id block = ^id(__unsafe_unretained id selfObj) {
            struct objc_super sup = { selfObj, superCls };
            id origRet = ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            return copiedWrapper(selfObj, origRet);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjectPrePostMethod(Class cls,
                                       SEL sel,
                                       void (^preHook)(id selfObj),
                                       id (^postHook)(id selfObj, id origRet)) {
    if (!cls || !sel || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedPre)(id) = [preHook copy];
    id (^copiedPost)(id, id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^id(__unsafe_unretained id selfObj) {
            if (copiedPre) copiedPre(selfObj);
            id origRet = origIMP ? ((id (*)(id, SEL))origIMP)(selfObj, sel) : nil;
            return copiedPost ? copiedPost(selfObj, origRet) : origRet;
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "@@:";
        id block = ^id(__unsafe_unretained id selfObj) {
            if (copiedPre) copiedPre(selfObj);
            struct objc_super sup = { selfObj, superCls };
            id origRet = ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            return copiedPost ? copiedPost(selfObj, origRet) : origRet;
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjectWithBoolPrePostMethod(Class cls,
                                               SEL sel,
                                               void (^preHook)(id selfObj, BOOL arg),
                                               id (^postHook)(id selfObj, BOOL arg, id origRet)) {
    if (!cls || !sel || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    void (^copiedPre)(id, BOOL) = [preHook copy];
    id (^copiedPost)(id, BOOL, id) = [postHook copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^id(__unsafe_unretained id selfObj, BOOL arg) {
            if (copiedPre) copiedPre(selfObj, arg);
            id origRet = origIMP ? ((id (*)(id, SEL, BOOL))origIMP)(selfObj, sel, arg) : nil;
            return copiedPost ? copiedPost(selfObj, arg, origRet) : origRet;
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "@@:B";
        id block = ^id(__unsafe_unretained id selfObj, BOOL arg) {
            if (copiedPre) copiedPre(selfObj, arg);
            struct objc_super sup = { selfObj, superCls };
            id origRet = ((id (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, sel, arg);
            return copiedPost ? copiedPost(selfObj, arg, origRet) : origRet;
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolReturnMethod(Class cls, SEL sel, BOOL (^wrapper)(id selfObj, BOOL origRet)) {
    if (!cls || !sel || !wrapper || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    BOOL (^copiedWrapper)(id, BOOL) = [wrapper copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^BOOL(__unsafe_unretained id selfObj) {
            BOOL origRet = origIMP ? ((BOOL (*)(id, SEL))origIMP)(selfObj, sel) : NO;
            return copiedWrapper(selfObj, origRet);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "B@:";
        id block = ^BOOL(__unsafe_unretained id selfObj) {
            struct objc_super sup = { selfObj, superCls };
            BOOL origRet = ((BOOL (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            return copiedWrapper(selfObj, origRet);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolReturnObjArgMethod(Class cls, SEL sel, BOOL (^wrapper)(id selfObj, id arg, BOOL origRet)) {
    if (!cls || !sel || !wrapper || !class_getInstanceMethod(cls, sel)) return;
    Method ownMethod = LGFFindOwnMethod(cls, sel);
    BOOL (^copiedWrapper)(id, id, BOOL) = [wrapper copy];

    if (ownMethod) {
        IMP origIMP = method_getImplementation(ownMethod);
        id block = ^BOOL(__unsafe_unretained id selfObj, __unsafe_unretained id arg) {
            BOOL origRet = origIMP ? ((BOOL (*)(id, SEL, id))origIMP)(selfObj, sel, arg) : NO;
            return copiedWrapper(selfObj, arg, origRet);
        };
        method_setImplementation(ownMethod, imp_implementationWithBlock(block));
    } else {
        Class superCls = class_getSuperclass(cls);
        Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
        if (!superCls || !superMethod) return;
        const char *types = method_getTypeEncoding(superMethod) ?: "B@:@";
        id block = ^BOOL(__unsafe_unretained id selfObj, __unsafe_unretained id arg) {
            struct objc_super sup = { selfObj, superCls };
            BOOL origRet = ((BOOL (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&sup, sel, arg);
            return copiedWrapper(selfObj, arg, origRet);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

// ============================================================================
// UIWindow sendEvent: (Scrubber Touch + Profile Double-Tap Account Switch)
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
    [mgr boostFpsForSeconds:0.75];

    for (UITouch *t in touches) {
        if (t.phase == UITouchPhaseMoved) {
            gLastTouchMoveTime = CACurrentMediaTime();
            break;
        }
    }

    UIView *tabBar = mgr.cachedTabBar;
    BOOL tabBarVisible = (tabBar && tabBar.window == self && !tabBar.hidden && tabBar.alpha >= 0.05);
    BOOL hasBars = (gTrackedProgressBars.count > 0);

    if (!hasBars && !tabBarVisible) return;

    BOOL touchEndedOrCancelled = NO;

    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan: {
                if (!hasBars) break;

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
                if (touch.phase == UITouchPhaseMoved) {
                    gLastTouchMoveTime = CACurrentMediaTime();
                }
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
            case UITouchPhaseEnded: {
                if (tabBarVisible && touch.tapCount == 2) {
                    UIView *profileBtn = LGFFindProfileTabButton(tabBar);
                    if (profileBtn) {
                        CGRect profileRect = [profileBtn convertRect:profileBtn.bounds toView:self];
                        CGPoint pt = [touch locationInView:self];
                        if (CGRectContainsPoint(CGRectInset(profileRect, -8.0, -8.0), pt)) {
                            CFTimeInterval tapTime = CACurrentMediaTime();
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                if (gLastProfileDoubleTapTime < tapTime - 0.05) {
                                    LGFTriggerProfileAccountSwitch();
                                }
                            });
                        }
                    }
                }
                if (hasBars && ([gCandidateScrubTouches containsObject:touch] || [gActiveScrubTouches containsObject:touch])) {
                    [gCandidateScrubTouches removeObject:touch];
                    [gActiveScrubTouches removeObject:touch];
                    touchEndedOrCancelled = YES;
                }
                break;
            }
            case UITouchPhaseCancelled: {
                if (hasBars && ([gCandidateScrubTouches containsObject:touch] || [gActiveScrubTouches containsObject:touch])) {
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

        // 1. TTKTabBar + TTKFakeTabBar + TTKTabBarController hooks:
        //    Keep custom GTok Liquid Glass & transparent background across ALL menus & transitions
        Class tabCls = gClsTTKTabBar ?: [UITabBar class];
        LGFHookVoidMethod(tabCls, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [[LGFEdgeBlurManager shared] noteTabBarSeen:v];
                LGFEnableProfileButtonGestures(v);
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
                LGFScheduleDeferredGTokEnforce(v);
            }
        });

        LGFHookVoidMethod(tabCls, @selector(layoutSubviews), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [[LGFEdgeBlurManager shared] noteTabBarSeen:v];
                LGFEnableProfileButtonGestures(v);
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
            }
        });

        LGFHookIntMethod(tabCls, NSSelectorFromString(@"updateLiquidGlassChromeWithInterfaceStyle:"), ^(id selfObj, NSInteger style) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
            }
        });

        LGFHookObjArgMethod(tabCls, NSSelectorFromString(@"updateBackgroundColor:"), ^(id selfObj, id arg) {
            UIView *v = (UIView *)selfObj;
            LGFEnforceGTokGlassStyle(v);
            [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
        });

        LGFHookDoubleMethod(tabCls, NSSelectorFromString(@"updateBackgroundAlpha:"), ^(id selfObj, CGFloat arg) {
            UIView *v = (UIView *)selfObj;
            LGFEnforceGTokGlassStyle(v);
            [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
        });

        LGFHookDoubleMethod(tabCls, NSSelectorFromString(@"updateCompactTabBarBackgroundAlpha:"), ^(id selfObj, CGFloat arg) {
            UIView *v = (UIView *)selfObj;
            [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
        });

        LGFHookBoolMethod(tabCls, NSSelectorFromString(@"setLiquidGlassFullBarBackgroundEnabled:"), ^(id selfObj, BOOL enabled) {
            if (!enabled) return;
            UIView *v = (UIView *)selfObj;
            SEL s = NSSelectorFromString(@"setLiquidGlassFullBarBackgroundEnabled:");
            if ([v respondsToSelector:s]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(v, s, NO);
            }
            [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
        });

        LGFHookBoolMethod(tabCls, @selector(setHidden:), ^(id selfObj, BOOL hidden) {
            UIView *v = (UIView *)selfObj;
            if (!hidden && v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
                LGFScheduleDeferredGTokEnforce(v);
            }
        });

        LGFHookDoubleMethod(tabCls, @selector(setAlpha:), ^(id selfObj, CGFloat alpha) {
            UIView *v = (UIView *)selfObj;
            if (alpha >= 0.01 && v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
            }
        });

        LGFHookObjectPrePostMethod(tabCls,
                                   NSSelectorFromString(@"makeTransitionGlassProxy"),
                                   ^(id selfObj) {
                                       UIView *v = (UIView *)selfObj;
                                       LGFEnforceGTokGlassStyle(v);
                                       [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:v];
                                   },
                                   ^id(id selfObj, id origRet) {
                                       if ([origRet isKindOfClass:[UIView class]]) {
                                           LGFCloneGTokGlassFromTabBar((UIView *)selfObj, (UIView *)origRet);
                                       }
                                       return origRet;
                                   });

        if (gClsTTKFakeTabBar) {
            LGFHookBoolMethod(gClsTTKFakeTabBar, @selector(setHidden:), ^(id selfObj, BOOL hidden) {
                if (!hidden) {
                    UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                    if (tb && tb.window) {
                        LGFEnforceGTokGlassStyle(tb);
                        [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                        LGFScheduleDeferredGTokEnforce(tb);
                    }
                }
            });

            LGFHookDoubleMethod(gClsTTKFakeTabBar, @selector(setAlpha:), ^(id selfObj, CGFloat alpha) {
                if (alpha >= 0.01) {
                    UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                    if (tb && tb.window) {
                        LGFEnforceGTokGlassStyle(tb);
                        [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                    }
                }
            });

            LGFHookObjectPrePostMethod(gClsTTKFakeTabBar,
                                       NSSelectorFromString(@"awe_snapshotView"),
                                       ^(id selfObj) {
                                           UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                           if (tb && tb.window) {
                                               LGFEnforceGTokGlassStyle(tb);
                                               [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                                           }
                                       },
                                       ^id(id selfObj, id origRet) {
                                           UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                           if ([origRet isKindOfClass:[UIView class]]) {
                                               LGFCloneGTokGlassFromTabBar(tb, (UIView *)origRet);
                                           }
                                           return origRet;
                                       });

            LGFHookObjectWithBoolPrePostMethod(gClsTTKFakeTabBar,
                                               NSSelectorFromString(@"awe_snapshotViewAfterScreenUpdates:"),
                                               ^(id selfObj, BOOL afterUpdates) {
                                                   UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                                   if (tb && tb.window) {
                                                       LGFEnforceGTokGlassStyle(tb);
                                                       [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                                                   }
                                               },
                                               ^id(id selfObj, BOOL afterUpdates, id origRet) {
                                                   UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                                   if ([origRet isKindOfClass:[UIView class]]) {
                                                       LGFCloneGTokGlassFromTabBar(tb, (UIView *)origRet);
                                                   }
                                                   return origRet;
                                               });

            LGFHookObjectWithBoolPrePostMethod(gClsTTKFakeTabBar,
                                               NSSelectorFromString(@"snapshotViewAfterScreenUpdates:"),
                                               ^(id selfObj, BOOL afterUpdates) {
                                                   UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                                   if (tb && tb.window) {
                                                       LGFEnforceGTokGlassStyle(tb);
                                                       [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                                                   }
                                               },
                                               ^id(id selfObj, BOOL afterUpdates, id origRet) {
                                                   UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                                                   if ([origRet isKindOfClass:[UIView class]]) {
                                                       LGFCloneGTokGlassFromTabBar(tb, (UIView *)origRet);
                                                   }
                                                   return origRet;
                                               });
        }

        if (gClsTTKTabBarController) {
            void (^enforceOnTabBarCtrl)(id) = ^(id selfObj) {
                UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                if (tb && tb.window) {
                    LGFEnforceGTokGlassStyle(tb);
                    LGFScheduleDeferredGTokEnforce(tb);
                    [[LGFEdgeBlurManager shared] hideTikTokTabBarBackgrounds:tb];
                }
            };
            LGFHookBoolMethod(gClsTTKTabBarController, @selector(viewWillAppear:), ^(id selfObj, BOOL anim) {
                enforceOnTabBarCtrl(selfObj);
            });
            LGFHookBoolMethod(gClsTTKTabBarController, @selector(viewDidAppear:), ^(id selfObj, BOOL anim) {
                enforceOnTabBarCtrl(selfObj);
            });
            LGFHookBoolMethod(gClsTTKTabBarController, NSSelectorFromString(@"updateTabbarThemeWithTransparent:"), ^(id selfObj, BOOL tr) {
                enforceOnTabBarCtrl(selfObj);
            });
            LGFHookVoidMethod(gClsTTKTabBarController, NSSelectorFromString(@"refreshTabbarThemeForSelectedButton"), ^(id selfObj) {
                enforceOnTabBarCtrl(selfObj);
            });
            LGFHookVoidMethod(gClsTTKTabBarController, NSSelectorFromString(@"fillBackground"), ^(id selfObj) {
                enforceOnTabBarCtrl(selfObj);
            });
            LGFHookBoolMethod(gClsTTKTabBarController, NSSelectorFromString(@"fillBackgroundColorWithTransparent:"), ^(id selfObj, BOOL tr) {
                enforceOnTabBarCtrl(selfObj);
            });
        }

        // 2. Player hooks (scroll-safe: NEVER mutate subviews synchronously inside didMoveToWindow / removeFromSuperview!)
        void (^onPlayerMovedToWindow)(id) = ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
                LGFCellBlurOverlay *ov = [gOverlayByPlayer objectForKey:v];
                if (ov) {
                    ov.currentPortalSource = nil;
                    ov.lastLayoutApplied = NO;
                }
                [[LGFEdgeBlurManager shared] boostFpsForSeconds:0.8];
            }
        };

        if (gClsTTKFeedPlayerContainer) {
            LGFHookVoidMethod(gClsTTKFeedPlayerContainer, @selector(didMoveToWindow), onPlayerMovedToWindow);
            LGFHookObjArgMethod(gClsTTKFeedPlayerContainer, NSSelectorFromString(@"updatePlayerController:"), ^(id selfObj, id ctrl) {
                LGFCellBlurOverlay *ov = [gOverlayByPlayer objectForKey:(UIView *)selfObj];
                if (ov) [ov resetForReuse];
            });
        }
        if (gClsAWEVideoPlayerView) {
            LGFHookVoidMethod(gClsAWEVideoPlayerView, @selector(didMoveToWindow), onPlayerMovedToWindow);
        }

        // 3. Progress bar hooks
        LGFHookVoidMethod(gClsProgressBar, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) LGFTrackProgressBar(v);
        });
        LGFHookVoidMethod(gClsProgressBar, @selector(layoutSubviews), ^(id selfObj) {
            LGFTrackProgressBar((UIView *)selfObj);
        });
        LGFHookVoidMethod(gClsDemaciaSlider, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window && LGFIsFeedProgressBar(v, v.window)) LGFTrackProgressBar(v);
        });

        // 4. Account switch hooks (Double-tap Profile button in hotbar to switch accounts)
        if (gClsTTKHybridABTest) {
            Class abMeta = object_getClass(gClsTTKHybridABTest);
            LGFHookObjectMethod(abMeta, NSSelectorFromString(@"profileTabDoubleTapSwitchConfig"), ^id(id selfObj, id origRet) {
                NSMutableDictionary *d = [origRet isKindOfClass:[NSDictionary class]]
                    ? [(NSDictionary *)origRet mutableCopy]
                    : [NSMutableDictionary dictionary];
                d[@"enable_profile_tab_double_tap_switch"] = @YES;
                return d;
            });
            LGFHookObjectMethod(abMeta, NSSelectorFromString(@"profileTabLongPressSwitchConfig"), ^id(id selfObj, id origRet) {
                NSMutableDictionary *d = [origRet isKindOfClass:[NSDictionary class]]
                    ? [(NSDictionary *)origRet mutableCopy]
                    : [NSMutableDictionary dictionary];
                d[@"enable_profile_tab_long_press_switch"] = @YES;
                return d;
            });
        }
        if (gClsAWEUserService) {
            LGFHookBoolReturnMethod(gClsAWEUserService, NSSelectorFromString(@"isDoubleTapAccountSwitchGestureEligible"), ^BOOL(id selfObj, BOOL origRet) {
                return YES;
            });
        }
        if (gClsTMUserServiceImp) {
            LGFHookBoolReturnMethod(gClsTMUserServiceImp, NSSelectorFromString(@"isDoubleTapAccountSwitchGestureEligible"), ^BOOL(id selfObj, BOOL origRet) {
                return YES;
            });
        }
        if (gClsTTKTabBarProfileItem) {
            LGFHookBoolReturnObjArgMethod(gClsTTKTabBarProfileItem, NSSelectorFromString(@"p_shouldShowEduDialogForTarget:"), ^BOOL(id selfObj, id arg, BOOL origRet) {
                return NO;
            });
            LGFHookVoidMethod(gClsTTKTabBarProfileItem, NSSelectorFromString(@"customHandleDoubleClick"), ^(id selfObj) {
                gLastProfileDoubleTapTime = CACurrentMediaTime();
            });
        }

        // 6. Window touch & native scrub notifications
        LGFSwizzle([UIWindow class], @selector(sendEvent:), (IMP)lgf_UIWindow_sendEvent, (IMP *)&orig_UIWindow_sendEvent);
        [[LGFNotificationListener shared] registerObservers];
        [[LGFEdgeBlurManager shared] start];
    });
}
