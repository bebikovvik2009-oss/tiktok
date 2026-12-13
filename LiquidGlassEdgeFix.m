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
// LiquidGlassEdgeFix v7
// 1. Double-tap Profile button in bottom hotbar opens TikTok account switcher.
// 2. Compact hotbar on scroll expands ONLY when scrolling UP (no idle timer);
//    icons keep 100% size and center cleanly inside the selection pill.
// 3. Smoother multi-stop bottom blur transition without blurring captions.
// 4. Zero black flash & zero stock Liquid Glass flicker when exiting Comments
//    or Settings (hooks transition glass proxies & lazy-resolves GTok symbols).
// 5. Fixes blur disappearing after swiping left out of Creator Profile back
//    to feed (rebinds _UIPortalView after detaches/hides & tracks feed scroll).
// 6. Silent white progress bar only while scrubbing; GTok Settings toggle.
// ============================================================================

typedef void (*LGFGTokTabBarFn)(UIView *);

static NSString *const kLGFCompactOnScrollKey = @"LGFCompactTabBarOnScroll";

// Cached runtime classes & GTok symbols
static Class gClsTTKTabBar = Nil;
static Class gClsTTKFakeTabBar = Nil;
static Class gClsTTKTabBarButton = Nil;
static Class gClsTTKTabBarProfileItem = Nil;
static Class gClsTTKHybridABTest = Nil;
static Class gClsAWEUserService = Nil;
static Class gClsTMUserServiceImp = Nil;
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
static BOOL gApplyingCompactLayout = NO;
static CFTimeInterval gLastProfileDoubleTapTime = 0.0;
static CFTimeInterval gLastDeferredGTokTime = 0.0;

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
static const void *kNormalGlassFrameKey = &kNormalGlassFrameKey;
static const void *kNormalGlassRadiusKey = &kNormalGlassRadiusKey;
static const void *kNormalPillFrameKey = &kNormalPillFrameKey;
static const void *kNormalPillRadiusKey = &kNormalPillRadiusKey;
static const void *kProfileGesturesConfiguredKey = &kProfileGesturesConfiguredKey;

static void LGFApplyMaskToProgressBar(UIView *bar, BOOL hide, BOOL animated);
static void LGFStyleProgressBarWhiteOnce(UIView *bar);
static void LGFEnforceGTokGlassStyle(UIView *tabBar);
static void LGFScheduleDeferredGTokEnforce(UIView *tabBar);
static void LGFEnableProfileButtonGestures(UIView *tabBar);
static UIView *LGFFindProfileTabButton(UIView *tabBar);
static void LGFTriggerProfileAccountSwitch(void);
static UIView *LGFFindLiquidGlassChromeView(UIView *tabBar);
static UIView *LGFFindSelectionPillView(UIView *tabBar, UIView *chromeView);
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
        gClsTTKFakeTabBar = NSClassFromString(@"TTKFakeTabBar");
        gClsTTKTabBarButton = NSClassFromString(@"TTKTabBarButton");
        gClsTTKTabBarProfileItem = NSClassFromString(@"TTKTabBarProfileItem");
        gClsTTKHybridABTest = NSClassFromString(@"TTKHybridABTest");
        gClsAWEUserService = NSClassFromString(@"AWEUserService");
        gClsTMUserServiceImp = NSClassFromString(@"TMUserServiceImp");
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

        LGFResolveGTokSymbols();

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
// Swift Subview Reader, Glass/Pill Discovery & Account Switch Helpers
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
            [cls containsString:@"GTok"]);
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
            if (r.size.width >= tbW * 0.60 && r.size.height >= 36.0 && r.size.width > bestW) {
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
            if (r.size.width >= 32.0 && r.size.width <= tbW * 0.48 &&
                r.size.height >= 28.0 && r.size.height <= 72.0 &&
                sub.layer.cornerRadius >= 12.0) {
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

static void LGFCloneGTokGlassFromTabBar(UIView *tabBar, UIView *targetRoot) {
    if (!tabBar || !targetRoot) return;
    UIView *srcChrome = LGFFindLiquidGlassChromeView(tabBar);
    UIVisualEffectView *srcGlass = [srcChrome isKindOfClass:[UIVisualEffectView class]]
        ? (UIVisualEffectView *)srcChrome
        : nil;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:targetRoot];
    NSInteger visited = 0;
    while (stack.count > 0 && visited < 60) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        visited++;

        if (srcGlass && [v isKindOfClass:[UIVisualEffectView class]] &&
            v.bounds.size.width >= tabBar.bounds.size.width * 0.50) {
            UIVisualEffectView *dstGlass = (UIVisualEffectView *)v;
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
        }

        NSString *cls = NSStringFromClass([v class]);
        if (!LGFIsProtectedTabGlassView(v)) {
            if ([cls rangeOfString:@"TabBarBackgroundView"].location != NSNotFound ||
                (gClsTTKTabBarBlurView && [v isKindOfClass:gClsTTKTabBarBlurView]) ||
                [cls isEqualToString:@"TTKTabBarBlurView"]) {
                v.hidden = YES;
            } else if (![v isKindOfClass:[UIVisualEffectView class]] && v.backgroundColor) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if ([v.backgroundColor getRed:&r green:&g blue:&b alpha:&a]) {
                    if (a > 0.05 && r < 0.12 && g < 0.12 && b < 0.12 &&
                        v.bounds.size.width >= tabBar.bounds.size.width * 0.60) {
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

static UIView *LGFFindProfileTabButton(UIView *tabBar) {
    if (!tabBar) return nil;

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

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];

    SEL buttonsSel = NSSelectorFromString(@"buttons");
    if ([tabBar respondsToSelector:buttonsSel]) {
        id arr = ((id (*)(id, SEL))objc_msgSend)(tabBar, buttonsSel);
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:[UIView class]]) {
                    UIView *bv = (UIView *)item;
                    if (!bv.hidden && bv.alpha >= 0.05) {
                        [seen addObject:[NSValue valueWithPointer:(__bridge const void *)bv]];
                        [buttons addObject:bv];
                    }
                }
            }
        }
    }

    if (buttons.count == 0) {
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

            if (!v.hidden && v.alpha >= 0.05 && gClsTTKTabBarButton && [v isKindOfClass:gClsTTKTabBarButton]) {
                NSValue *key = [NSValue valueWithPointer:(__bridge const void *)v];
                if (![seen containsObject:key]) {
                    [seen addObject:key];
                    [buttons addObject:v];
                }
                continue;
            }
            if (d < 2) {
                for (UIView *sub in v.subviews) {
                    [queue addObject:sub];
                    [depths addObject:@(d + 1)];
                }
            }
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
        NSString *cls = NSStringFromClass([btn class]);
        if ([cls containsString:@"Plus"]) continue;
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
@property (nonatomic, assign) BOOL lastHiddenForBlackBottom;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenBgViews;
@property (nonatomic, strong) NSHashTable<UIView *> *clearedBgColorViews;
@property (nonatomic, assign) CFTimeInterval lastTreeSearchTime;
@property (nonatomic, assign) CFTimeInterval lastBgHideTime;

// Compact hotbar on scroll
@property (nonatomic, assign) BOOL isCompactMode;
@property (nonatomic, assign) CGFloat lastFeedOffsetY;
@property (nonatomic, assign) CGFloat scrollAccumDelta;
@property (nonatomic, assign) CFTimeInterval compactAnimEndTime;

+ (instancetype)shared;
- (void)start;
- (void)noteTabBarSeen:(UIView *)tabBar;
- (void)syncNowForTabBar:(UIView *)tabBar;
- (void)hideTikTokTabBarBackgrounds:(UIView *)tabBar;
- (void)recordNormalTabBarGeometry:(UIView *)tabBar;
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
        _lastHiddenForBlackBottom = NO;
        _isCompactMode = NO;
        _lastFeedOffsetY = 0.0;
        _scrollAccumDelta = 0.0;
        _compactAnimEndTime = 0.0;

        _outerHost = [[UIView alloc] initWithFrame:CGRectZero];
        _outerHost.clipsToBounds = YES;
        _outerHost.userInteractionEnabled = NO;
        _outerHost.backgroundColor = [UIColor clearColor];
        _outerHost.hidden = YES;

        _outerMask = [CAGradientLayer layer];
        _outerMask.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.02].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.08].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.24].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.54].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.85].CGColor,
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
                [filter setValue:@34 forKey:@"inputRadius"];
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
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.00].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.14].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.34].CGColor,
            (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.52].CGColor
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

- (void)ensurePortalsForPlayer:(UIView *)player forceRebind:(BOOL)forceRebind {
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
        if (forceRebind || self.currentPortalSource != player) {
            SEL setSrcSel = NSSelectorFromString(@"setSourceView:");
            if (self.portalTop && [self.portalTop respondsToSelector:setSrcSel]) {
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, nil);
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalTop, setSrcSel, player);
            }
            if (self.portalBottom && [self.portalBottom respondsToSelector:setSrcSel]) {
                ((void (*)(id, SEL, UIView *))objc_msgSend)(self.portalBottom, setSrcSel, nil);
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
                    [self.portalTopLayer setValue:nil forKey:@"sourceLayer"];
                    [self.portalTopLayer setValue:player.layer forKey:@"sourceLayer"];
                }
                if (self.portalBottomLayer) {
                    [self.portalBottomLayer setValue:nil forKey:@"sourceLayer"];
                    [self.portalBottomLayer setValue:player.layer forKey:@"sourceLayer"];
                }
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

    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    UIView *pillView = LGFFindSelectionPillView(tabBar, glassView);

    CGFloat tbW = tabBar.bounds.size.width;
    CGFloat tbH = tabBar.bounds.size.height;

    for (UIView *sub in tabBar.subviews) {
        if (sub == glassView || sub == pillView) continue;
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

        if (v == glassView || v == pillView) continue;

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
            if (sib == tabBar || sib == self.outerHost || sib == glassView || sib == pillView ||
                [sib isKindOfClass:[UIVisualEffectView class]]) continue;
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
    self.currentPortalSource = nil;
    self.lastBgHideTime = 0.0;
    self.lastHiddenTabBar = nil;
    self.lastLayoutApplied = NO;
    self.lastHiddenForBlackBottom = NO;
    self.scrollAccumDelta = 0.0;

    if (!self.outerHost.hidden) self.outerHost.hidden = YES;
    self.outerHost.alpha = 0.0;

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
    CGFloat winW = win.bounds.size.width;
    UIScrollView *bestFallback = nil;
    UIView *cur = player.superview;
    while (cur && cur != win) {
        if ([cur isKindOfClass:[UIScrollView class]] && cur.bounds.size.height > winH * 0.5) {
            UIScrollView *sv = (UIScrollView *)cur;
            NSString *cls = NSStringFromClass([sv class]);
            if ([cls containsString:@"Horizontal"]) {
                cur = cur.superview;
                continue;
            }
            BOOL looksHorizontalOnly = (sv.contentSize.width > sv.bounds.size.width + 10.0 &&
                                        sv.contentSize.height <= sv.bounds.size.height + 10.0 &&
                                        sv.bounds.size.width >= winW * 0.8);
            if (looksHorizontalOnly) {
                cur = cur.superview;
                continue;
            }
            if ([sv isKindOfClass:[UITableView class]] ||
                [cls containsString:@"FeedTable"] ||
                ([cls containsString:@"Feed"] && ![cls containsString:@"Container"])) {
                return sv;
            }
            if (!bestFallback) {
                bestFallback = sv;
            }
        }
        cur = cur.superview;
    }
    return bestFallback;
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

// MARK: Compact Hotbar on Scroll (Shrinks Glass Capsule Only, Keeps Full-Size Centered Icons)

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

- (BOOL)isBadgeOrIndicatorView:(UIView *)v {
    if (!v) return NO;
    if ([v isKindOfClass:[UILabel class]]) {
        return [self isBadgeOrIndicatorLabel:(UILabel *)v];
    }
    NSString *cls = NSStringFromClass([v class]);
    if ([cls containsString:@"Badge"] || [cls containsString:@"Notice"] ||
        [cls containsString:@"Unread"] || [cls containsString:@"Bubble"] ||
        [cls containsString:@"Dot"]) {
        return YES;
    }
    CGSize sz = v.bounds.size;
    if (sz.width > 0.0 && sz.width <= 12.0 && sz.height > 0.0 && sz.height <= 12.0 &&
        v.layer.cornerRadius >= 2.0 && v.backgroundColor &&
        CGColorGetAlpha(v.backgroundColor.CGColor) > 0.2) {
        return YES;
    }
    return NO;
}

- (BOOL)view:(UIView *)candidate isDescendantOfAny:(NSArray<UIView *> *)views {
    for (UIView *root in views) {
        if (candidate == root || [candidate isDescendantOfView:root]) {
            return YES;
        }
    }
    return NO;
}

- (void)recordNormalTabBarGeometry:(UIView *)tabBar {
    if (!tabBar || self.isCompactMode || gApplyingCompactLayout) return;
    if (!CGAffineTransformIsIdentity(tabBar.transform)) return;

    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    if (glassView && !CGRectIsEmpty(glassView.frame) && glassView.frame.size.height >= 36.0) {
        objc_setAssociatedObject(tabBar, kNormalGlassFrameKey, [NSValue valueWithCGRect:glassView.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(tabBar, kNormalGlassRadiusKey, @(glassView.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIView *pillView = LGFFindSelectionPillView(tabBar, glassView);
    if (pillView && !CGRectIsEmpty(pillView.frame) && pillView.frame.size.height >= 28.0) {
        objc_setAssociatedObject(tabBar, kNormalPillFrameKey, [NSValue valueWithCGRect:pillView.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(tabBar, kNormalPillRadiusKey, @(pillView.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

- (void)collectTabBarElementsInTabBar:(UIView *)tabBar
                              titles:(NSMutableArray<UILabel *> *)titles
                          plusTargets:(NSMutableArray<UIView *> *)plusTargets
                       buttonIconSets:(NSMutableArray<NSMutableArray<UIView *> *> *)buttonIconSets
                      buttonBadgeSets:(NSMutableArray<NSMutableArray<UIView *> *> *)buttonBadgeSets {
    NSMutableArray<UIView *> *buttonViews = [NSMutableArray array];
    NSMutableSet<NSValue *> *seenButtons = [NSMutableSet set];

    SEL buttonsSel = NSSelectorFromString(@"buttons");
    if ([tabBar respondsToSelector:buttonsSel]) {
        id arr = ((id (*)(id, SEL))objc_msgSend)(tabBar, buttonsSel);
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:[UIView class]]) {
                    UIView *bv = (UIView *)item;
                    if (!bv.hidden && bv.alpha >= 0.05 && bv.bounds.size.width > 1.0) {
                        NSValue *k = [NSValue valueWithPointer:(__bridge const void *)bv];
                        if (![seenButtons containsObject:k]) {
                            [seenButtons addObject:k];
                            [buttonViews addObject:bv];
                        }
                    }
                }
            }
        }
    }

    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    NSMutableArray<UIView *> *scanRoots = [NSMutableArray arrayWithObject:tabBar];
    if ([glassView isKindOfClass:[UIVisualEffectView class]]) {
        [scanRoots addObject:((UIVisualEffectView *)glassView).contentView];
    }
    for (UIView *root in scanRoots) {
        for (UIView *sub in root.subviews) {
            if (sub.hidden || sub.alpha < 0.05 || sub.bounds.size.width <= 1.0) continue;
            NSString *cls = NSStringFromClass([sub class]);
            BOOL isBtn = (gClsTTKTabBarButton && [sub isKindOfClass:gClsTTKTabBarButton]) ||
                         [cls containsString:@"Plus"] ||
                         [cls containsString:@"TabBarButton"];
            if (isBtn && ![cls containsString:@"ContentView"]) {
                NSValue *k = [NSValue valueWithPointer:(__bridge const void *)sub];
                if (![seenButtons containsObject:k]) {
                    [seenButtons addObject:k];
                    [buttonViews addObject:sub];
                }
            }
        }
    }

    SEL contentViewSel = NSSelectorFromString(@"contentView");
    SEL imgSel = NSSelectorFromString(@"imageView");
    SEL selImgSel = NSSelectorFromString(@"selectedImageView");
    SEL customSel = NSSelectorFromString(@"customView");

    for (UIView *btn in buttonViews) {
        NSString *btnCls = NSStringFromClass([btn class]);

        // Collect all non-badge tab title UILabels inside this button
        NSMutableArray<UIView *> *lblQueue = [NSMutableArray arrayWithObject:btn];
        NSInteger lblVisited = 0;
        while (lblQueue.count > 0 && lblVisited < 30) {
            UIView *v = lblQueue.firstObject;
            [lblQueue removeObjectAtIndex:0];
            lblVisited++;
            if ([v isKindOfClass:[UILabel class]]) {
                UILabel *lbl = (UILabel *)v;
                if (lbl.text.length > 0 && ![self isBadgeOrIndicatorLabel:lbl]) {
                    [titles addObject:lbl];
                }
            } else {
                for (UIView *sub in v.subviews) [lblQueue addObject:sub];
            }
        }

        if ([btnCls containsString:@"Plus"]) {
            [plusTargets addObject:btn];
            continue;
        }

        UIView *cv = btn;
        if ([btn respondsToSelector:contentViewSel]) {
            id obj = ((id (*)(id, SEL))objc_msgSend)(btn, contentViewSel);
            if ([obj isKindOfClass:[UIView class]]) cv = (UIView *)obj;
        }

        NSMutableArray<UIView *> *btnIcons = [NSMutableArray array];
        NSMutableSet<NSValue *> *seenIcons = [NSMutableSet set];
        void (^addIcon)(UIView *) = ^(UIView *candidate) {
            if (![candidate isKindOfClass:[UIView class]] || candidate == cv || candidate == btn) return;
            if ([candidate isKindOfClass:[UILabel class]] || [self isBadgeOrIndicatorView:candidate]) return;
            NSValue *k = [NSValue valueWithPointer:(__bridge const void *)candidate];
            if ([seenIcons containsObject:k]) return;
            if ([self view:candidate isDescendantOfAny:btnIcons]) return;
            [seenIcons addObject:k];
            [btnIcons addObject:candidate];
        };

        if ([cv respondsToSelector:imgSel]) {
            addIcon(((id (*)(id, SEL))objc_msgSend)(cv, imgSel));
        }
        if ([cv respondsToSelector:selImgSel]) {
            addIcon(((id (*)(id, SEL))objc_msgSend)(cv, selImgSel));
        }
        if ([cv respondsToSelector:customSel]) {
            addIcon(((id (*)(id, SEL))objc_msgSend)(cv, customSel));
        } else {
            addIcon(LGFReadSwiftSubviewIvar(cv, "customView"));
        }
        addIcon(LGFReadSwiftSubviewIvar(cv, "$__lazy_storage_$_animationView"));

        if (btnIcons.count == 0) {
            NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:cv.subviews];
            NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
            for (NSUInteger i = 0; i < cv.subviews.count; i++) [depths addObject:@1];
            NSInteger vis = 0;
            while (q.count > 0 && vis < 24) {
                UIView *v = q.firstObject;
                NSInteger d = [depths.firstObject integerValue];
                [q removeObjectAtIndex:0];
                [depths removeObjectAtIndex:0];
                vis++;

                if ([v isKindOfClass:[UILabel class]] || [self isBadgeOrIndicatorView:v]) continue;
                CGSize sz = v.bounds.size;
                NSString *vcls = NSStringFromClass([v class]);
                BOOL isIconClass = [v isKindOfClass:[UIImageView class]] ||
                                   [vcls containsString:@"Lottie"] ||
                                   [vcls containsString:@"Animation"] ||
                                   [vcls containsString:@"Avatar"];
                if (isIconClass && sz.width >= 14.0 && sz.width <= 46.0 && sz.height >= 14.0 && sz.height <= 46.0) {
                    addIcon(v);
                    continue;
                }
                if (d < 2) {
                    for (UIView *sub in v.subviews) {
                        [q addObject:sub];
                        [depths addObject:@(d + 1)];
                    }
                }
            }
        }

        NSMutableArray<UIView *> *btnBadges = [NSMutableArray array];
        NSMutableArray<UIView *> *bq = [NSMutableArray arrayWithArray:btn.subviews];
        NSInteger bvis = 0;
        while (bq.count > 0 && bvis < 30) {
            UIView *v = bq.firstObject;
            [bq removeObjectAtIndex:0];
            bvis++;
            if (v == btn || v == cv) {
                for (UIView *sub in v.subviews) [bq addObject:sub];
                continue;
            }
            if ([self view:v isDescendantOfAny:btnIcons]) continue;
            if ([self isBadgeOrIndicatorView:v] &&
                ![self view:v isDescendantOfAny:btnBadges] &&
                v.bounds.size.width <= 36.0 && v.bounds.size.height <= 26.0) {
                [btnBadges addObject:v];
                continue;
            }
            for (UIView *sub in v.subviews) [bq addObject:sub];
        }

        [buttonIconSets addObject:btnIcons];
        [buttonBadgeSets addObject:btnBadges];
    }
}

- (void)setTabBarCompact:(BOOL)compact tabBar:(UIView *)tabBar animated:(BOOL)animated forceReapply:(BOOL)forceReapply {
    if (!tabBar || gApplyingCompactLayout) return;
    if (!forceReapply && self.isCompactMode == compact) return;

    if (compact && !self.isCompactMode) {
        [self recordNormalTabBarGeometry:tabBar];
    }

    gApplyingCompactLayout = YES;
    self.isCompactMode = compact;
    tabBar.transform = CGAffineTransformIdentity;

    BOOL gtokIconsOnly = [[NSUserDefaults standardUserDefaults] boolForKey:@"GTokTabBarIconsOnly"];
    UIView *glassView = LGFFindLiquidGlassChromeView(tabBar);
    UIView *pillView = LGFFindSelectionPillView(tabBar, glassView);

    NSValue *glassRectVal = objc_getAssociatedObject(tabBar, kNormalGlassFrameKey);
    NSNumber *glassRadVal = objc_getAssociatedObject(tabBar, kNormalGlassRadiusKey);
    NSValue *pillRectVal = objc_getAssociatedObject(tabBar, kNormalPillFrameKey);
    NSNumber *pillRadVal = objc_getAssociatedObject(tabBar, kNormalPillRadiusKey);

    CGRect origGlassFrame = glassRectVal ? [glassRectVal CGRectValue] : (glassView ? glassView.frame : CGRectZero);
    CGFloat origGlassRadius = glassRadVal ? [glassRadVal doubleValue] : (glassView ? glassView.layer.cornerRadius : 0.0);
    CGRect origPillFrame = pillRectVal ? [pillRectVal CGRectValue] : (pillView ? pillView.frame : CGRectZero);
    CGFloat origPillRadius = pillRadVal ? [pillRadVal doubleValue] : (pillView ? pillView.layer.cornerRadius : 0.0);

    NSMutableArray<UILabel *> *titles = [NSMutableArray array];
    NSMutableArray<UIView *> *plusTargets = [NSMutableArray array];
    NSMutableArray<NSMutableArray<UIView *> *> *buttonIconSets = [NSMutableArray array];
    NSMutableArray<NSMutableArray<UIView *> *> *buttonBadgeSets = [NSMutableArray array];
    [self collectTabBarElementsInTabBar:tabBar
                                 titles:titles
                            plusTargets:plusTargets
                         buttonIconSets:buttonIconSets
                        buttonBadgeSets:buttonBadgeSets];

    CGFloat screenScale = tabBar.window.screen.scale ?: [UIScreen mainScreen].scale;
    if (screenScale < 1.0) screenScale = 2.0;

    void (^applyBlock)(void) = ^{
        CGFloat targetCenterYInTabBar = CGRectGetMidY(tabBar.bounds);

        if (glassView && !CGRectIsEmpty(origGlassFrame)) {
            if (compact) {
                CGFloat dH = round(origGlassFrame.size.height * 0.20);
                CGFloat newGlassH = MAX(42.0, origGlassFrame.size.height - dH);
                CGFloat actualDH = origGlassFrame.size.height - newGlassH;
                glassView.transform = CGAffineTransformIdentity;
                glassView.frame = CGRectMake(origGlassFrame.origin.x,
                                             origGlassFrame.origin.y + actualDH,
                                             origGlassFrame.size.width,
                                             newGlassH);
                CGFloat baseR = (origGlassRadius > 0.1) ? origGlassRadius : (newGlassH * 0.5);
                CGFloat newGlassR = MIN(baseR, newGlassH * 0.5);
                glassView.layer.cornerRadius = newGlassR;
                if (glassView.layer.shadowPath != NULL) {
                    glassView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:glassView.bounds cornerRadius:newGlassR].CGPath;
                }
                CGRect compactGlassInTabBar = [glassView convertRect:glassView.bounds toView:tabBar];
                targetCenterYInTabBar = CGRectGetMidY(compactGlassInTabBar);

                if (pillView && pillView.superview && !CGRectIsEmpty(origPillFrame)) {
                    CGFloat pillPad = MAX(3.0, (origGlassFrame.size.height - origPillFrame.size.height) * 0.5);
                    CGFloat newPillH = MAX(34.0, newGlassH - pillPad * 2.0);
                    CGPoint midInPillSuper = [tabBar convertPoint:CGPointMake(0.0, targetCenterYInTabBar) toView:pillView.superview];
                    CGFloat newPillY = round((midInPillSuper.y - newPillH * 0.5) * screenScale) / screenScale;
                    CGRect curPillFrame = pillView.frame;
                    pillView.transform = CGAffineTransformIdentity;
                    pillView.frame = CGRectMake(curPillFrame.origin.x, newPillY, curPillFrame.size.width, newPillH);
                    pillView.layer.cornerRadius = newPillH * 0.5;
                }
            } else {
                glassView.transform = CGAffineTransformIdentity;
                glassView.frame = origGlassFrame;
                if (origGlassRadius > 0.1) {
                    glassView.layer.cornerRadius = origGlassRadius;
                }
                if (glassView.layer.shadowPath != NULL) {
                    glassView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:glassView.bounds cornerRadius:glassView.layer.cornerRadius].CGPath;
                }
                if (pillView && !CGRectIsEmpty(origPillFrame)) {
                    CGRect curPillFrame = pillView.frame;
                    pillView.transform = CGAffineTransformIdentity;
                    pillView.frame = CGRectMake(curPillFrame.origin.x,
                                                origPillFrame.origin.y,
                                                curPillFrame.size.width,
                                                origPillFrame.size.height);
                    if (origPillRadius > 0.1) {
                        pillView.layer.cornerRadius = origPillRadius;
                    }
                }
            }
        } else if (pillView && pillView.superview && !CGRectIsEmpty(origPillFrame)) {
            CGRect pillInTabBar = [pillView convertRect:pillView.bounds toView:tabBar];
            targetCenterYInTabBar = CGRectGetMidY(pillInTabBar);
        }

        CGFloat targetLabelAlpha = (compact || gtokIconsOnly) ? 0.0 : 1.0;
        for (UILabel *lbl in titles) {
            lbl.alpha = targetLabelAlpha;
        }

        for (UIView *plusBtn in plusTargets) {
            plusBtn.transform = CGAffineTransformIdentity;
            if (compact) {
                CGRect visRect = CGRectNull;
                for (UIView *sub in plusBtn.subviews) {
                    if (!sub.hidden && sub.alpha >= 0.05 && !CGRectIsEmpty(sub.bounds)) {
                        CGRect r = [sub convertRect:sub.bounds toView:tabBar];
                        visRect = CGRectIsNull(visRect) ? r : CGRectUnion(visRect, r);
                    }
                }
                if (CGRectIsNull(visRect) || CGRectIsEmpty(visRect)) {
                    visRect = [plusBtn convertRect:plusBtn.bounds toView:tabBar];
                }
                CGFloat dy = round((targetCenterYInTabBar - CGRectGetMidY(visRect)) * screenScale) / screenScale;
                plusBtn.transform = CGAffineTransformMakeTranslation(0.0, dy);
            }
        }

        for (NSUInteger i = 0; i < buttonIconSets.count; i++) {
            NSMutableArray<UIView *> *icons = buttonIconSets[i];
            NSMutableArray<UIView *> *badges = buttonBadgeSets[i];

            if (!compact) {
                for (UIView *icon in icons) icon.transform = CGAffineTransformIdentity;
                for (UIView *badge in badges) badge.transform = CGAffineTransformIdentity;
                continue;
            }

            CGFloat fallbackDeltaY = 0.0;
            BOOL hasFallback = NO;
            NSMutableArray<NSNumber *> *computedDeltas = [NSMutableArray arrayWithCapacity:icons.count];

            for (UIView *icon in icons) {
                icon.transform = CGAffineTransformIdentity;
                if (icon.bounds.size.width >= 8.0 && icon.bounds.size.height >= 8.0 && !CGRectIsEmpty(icon.frame)) {
                    CGRect iconInTabBar = [icon convertRect:icon.bounds toView:tabBar];
                    CGFloat dy = round((targetCenterYInTabBar - CGRectGetMidY(iconInTabBar)) * screenScale) / screenScale;
                    if (!hasFallback) {
                        fallbackDeltaY = dy;
                        hasFallback = YES;
                    }
                    [computedDeltas addObject:@(dy)];
                } else {
                    [computedDeltas addObject:@(NAN)];
                }
            }

            for (NSUInteger j = 0; j < icons.count; j++) {
                UIView *icon = icons[j];
                CGFloat dy = [computedDeltas[j] doubleValue];
                if (isnan(dy)) dy = hasFallback ? fallbackDeltaY : 0.0;
                icon.transform = CGAffineTransformMakeTranslation(0.0, dy);
            }

            for (UIView *badge in badges) {
                badge.transform = hasFallback
                    ? CGAffineTransformMakeTranslation(0.0, fallbackDeltaY)
                    : CGAffineTransformIdentity;
            }
        }
    };

    if (animated) {
        self.compactAnimEndTime = CACurrentMediaTime() + 0.30;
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

    gApplyingCompactLayout = NO;
}

- (void)onCompactSettingChanged {
    if (!LGFCompactOnScrollEnabled()) {
        self.scrollAccumDelta = 0.0;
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
    LGFEnableProfileButtonGestures(tabBar);

    UIView *player = [self pickActivePlayerInWindow:win];
    if (player && (!self.cachedFeedScrollView || self.cachedFeedScrollView.window != win || self.cachedFeedScrollView.hidden)) {
        UIScrollView *sv = [self findAncestorScrollViewForPlayer:player inWindow:win];
        if (sv) self.cachedFeedScrollView = sv;
    }

    UIScrollView *feedSV = self.cachedFeedScrollView;
    if (!feedSV || feedSV.window != win || feedSV.hidden || feedSV.alpha < 0.05) {
        return;
    }

    [self hideTikTokTabBarBackgrounds:tabBar];
    if (!tabBar || tabBar.window != win || tabBar.hidden || tabBar.alpha < 0.01) {
        return;
    }

    self.outerHost.alpha = tabBar.alpha;
    if (player && player.window == win && !player.hidden && player.alpha >= 0.05) {
        self.lastLayoutApplied = NO;
        [self updateLayoutForTabBar:tabBar player:player inWindow:win];
    }
}

- (void)updateLayoutForTabBar:(UIView *)tabBar player:(UIView *)player inWindow:(UIWindow *)win {
    CGFloat winW = win.bounds.size.width;
    CGFloat winH = win.bounds.size.height;

    CGRect tabBarRectInWin = [tabBar convertRect:tabBar.bounds toView:win];
    CGFloat tabBarTop = CGRectGetMinY(tabBarRectInWin);

    if (tabBarTop >= winH - 10.0) {
        if (!self.outerHost.hidden) {
            self.outerHost.hidden = YES;
        }
        self.lastLayoutApplied = NO;
        return;
    }

    if (tabBarTop > winH * 0.5 && tabBarTop < winH - 10.0) {
        gSettledEdge = tabBarTop;
    }

    CGFloat edge = gSettledEdge;
    CGRect playerRectInWin = [player convertRect:player.bounds toView:win];
    if (playerRectInWin.size.height <= winH * 0.20 || edge >= winH - 4.0 || edge <= 100.0) {
        return;
    }

    if (fabs(playerRectInWin.origin.x) >= winW * 0.92) {
        if (!self.outerHost.hidden) {
            self.outerHost.hidden = YES;
        }
        self.currentPortalSource = nil;
        self.lastLayoutApplied = NO;
        return;
    }

    UIView *host = tabBar.superview;
    if (!host) return;

    CGFloat actualVideoBottom = LGFActualVideoBottomY(player, win);
    CGFloat playerMaxY = CGRectGetMaxY(playerRectInWin);
    BOOL isFullFeedContainer = (playerRectInWin.size.height >= winH * 0.65 && playerMaxY >= edge - 8.0);
    BOOL isCenteredSmallVideo = (playerRectInWin.origin.y >= 40.0 && playerMaxY < edge - 5.0);
    BOOL isBlackBottomVideo = (isFullFeedContainer && actualVideoBottom < edge - 5.0) || isCenteredSmallVideo;
    BOOL expectedHidden = isBlackBottomVideo;

    if (self.lastLayoutApplied &&
        player == self.lastLaidOutPlayer &&
        self.currentPortalSource == player &&
        self.outerHost.superview == host &&
        self.outerHost.hidden == expectedHidden &&
        expectedHidden == self.lastHiddenForBlackBottom &&
        CGRectEqualToRect(playerRectInWin, self.lastPlayerRect) &&
        fabs(edge - self.lastEdge) < 0.25 &&
        fabs(actualVideoBottom - self.lastVideoBottomY) < 1.0 &&
        CGSizeEqualToSize(win.bounds.size, self.lastWinSize)) {
        return;
    }

    BOOL wasHidden = self.outerHost.hidden;

    self.lastLaidOutPlayer = player;
    self.lastPlayerRect = playerRectInWin;
    self.lastEdge = edge;
    self.lastVideoBottomY = actualVideoBottom;
    self.lastWinSize = win.bounds.size;
    self.lastHiddenForBlackBottom = expectedHidden;
    self.lastLayoutApplied = YES;

    if (isBlackBottomVideo) {
        if (!self.outerHost.hidden) {
            self.outerHost.hidden = YES;
        }
        return;
    }

    [self ensurePortalsForPlayer:player forceRebind:(wasHidden || self.currentPortalSource != player)];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (self.outerHost.superview != host) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    } else if ([host.subviews indexOfObject:self.outerHost] > [host.subviews indexOfObject:tabBar]) {
        [host insertSubview:self.outerHost belowSubview:tabBar];
    }

    CGFloat overlap = 26.0;
    CGFloat hostTopY = MAX(0.0, edge - overlap);
    CGFloat actualOverlap = edge - hostTopY;
    CGFloat totalH = MAX(1.0, winH - hostTopY);

    CGRect outerWinRect = CGRectMake(playerRectInWin.origin.x, hostTopY, winW, totalH);
    CGRect outerHostRect = [win convertRect:outerWinRect toView:host];
    self.outerHost.frame = outerHostRect;
    self.outerHost.alpha = tabBar.alpha;
    self.outerHost.hidden = NO;

    self.outerMask.frame = self.outerHost.bounds;
    CGFloat ovRatio = MIN(0.95, actualOverlap / totalH);
    self.outerMask.locations = @[
        @0.0,
        @(0.20 * ovRatio),
        @(0.40 * ovRatio),
        @(0.58 * ovRatio),
        @(0.74 * ovRatio),
        @(0.88 * ovRatio),
        @(0.96 * ovRatio),
        @1.0
    ];

    self.blurContainer.frame = self.outerHost.bounds;
    if (self.fallbackBlurView) {
        self.fallbackBlurView.frame = self.outerHost.bounds;
    }

    self.matteVeilView.frame = self.outerHost.bounds;
    self.matteVeilLayer.frame = self.matteVeilView.bounds;
    self.matteVeilLayer.locations = @[
        @0.0,
        @(0.65 * ovRatio),
        @(MIN(0.95, 1.15 * ovRatio)),
        @1.0
    ];

    CGFloat py = playerRectInWin.origin.y;
    CGFloat playerW = playerRectInWin.size.width;
    CGFloat playerH = playerRectInWin.size.height;
    CGFloat pMaxY = MIN(py + playerH, actualVideoBottom);
    CGFloat playerMidX = CGRectGetMidX(playerRectInWin) - outerWinRect.origin.x;
    CGFloat realBottomInHost = MIN(totalH, MAX(0.0, pMaxY - hostTopY));

    self.realClip.frame = CGRectMake(0.0, 0.0, winW, realBottomInHost);
    CGFloat mirrorY = MAX(0.0, realBottomInHost - 2.0);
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
    if (player && (player != self.lastLaidOutPlayer ||
                   !self.cachedFeedScrollView ||
                   self.cachedFeedScrollView.window != win ||
                   self.cachedFeedScrollView.hidden ||
                   self.cachedFeedScrollView.alpha < 0.05)) {
        UIScrollView *sv = [self findAncestorScrollViewForPlayer:player inWindow:win];
        if (sv && sv != self.cachedFeedScrollView) {
            self.cachedFeedScrollView = sv;
            self.lastFeedOffsetY = sv.contentOffset.y;
            self.scrollAccumDelta = 0.0;
        }
    }

    UIScrollView *feedSV = self.cachedFeedScrollView;
    BOOL feedAlive = (feedSV && feedSV.window == win && !feedSV.hidden && feedSV.alpha >= 0.05);

    if (!feedAlive || !tabBar || tabBar.window != win) {
        [self restoreHiddenBackgroundsAndHideOverlays];
        return;
    }

    if (tabBar != self.lastHiddenTabBar || (now - self.lastBgHideTime >= 1.0)) {
        self.lastHiddenTabBar = tabBar;
        self.lastBgHideTime = now;
        [self hideTikTokTabBarBackgrounds:tabBar];
        LGFEnableProfileButtonGestures(tabBar);
    }

    if (tabBar.hidden || tabBar.alpha < 0.01) {
        if (!self.outerHost.hidden) {
            self.outerHost.hidden = YES;
        }
        self.outerHost.alpha = 0.0;
        self.lastLayoutApplied = NO;
        return;
    }

    self.outerHost.alpha = tabBar.alpha;

    // Handle Instagram-style compact hotbar on feed scroll (expands ONLY on scroll UP)
    if (LGFCompactOnScrollEnabled()) {
        CGFloat offY = feedSV.contentOffset.y;
        CGFloat dy = offY - self.lastFeedOffsetY;
        self.lastFeedOffsetY = offY;

        if (fabs(dy) > win.bounds.size.height * 1.5) {
            self.scrollAccumDelta = 0.0;
        } else if (dy > 0.5) {
            if (self.scrollAccumDelta < 0.0) self.scrollAccumDelta = 0.0;
            self.scrollAccumDelta += dy;
            if (self.scrollAccumDelta >= 12.0) {
                [self setTabBarCompact:YES tabBar:tabBar animated:YES forceReapply:NO];
            }
        } else if (dy < -0.5) {
            if (self.scrollAccumDelta > 0.0) self.scrollAccumDelta = 0.0;
            self.scrollAccumDelta += dy;
            if (self.scrollAccumDelta <= -12.0) {
                [self setTabBarCompact:NO tabBar:tabBar animated:YES forceReapply:NO];
            }
        }
    } else if (self.isCompactMode) {
        self.scrollAccumDelta = 0.0;
        [self setTabBarCompact:NO tabBar:tabBar animated:YES forceReapply:NO];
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
    LGFResolveGTokSymbols();

    LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
    BOOL wasCompact = mgr.isCompactMode;
    BOOL animActive = (CACurrentMediaTime() < mgr.compactAnimEndTime);

    if (wasCompact && !animActive) {
        [mgr setTabBarCompact:NO tabBar:tabBar animated:NO forceReapply:YES];
    }

    if (gGTokOrganizerLayout) {
        gGTokOrganizerLayout(tabBar);
    }
    if (gGTokGlassApply) {
        gGTokGlassApply(tabBar);
    }

    if (!wasCompact) {
        [mgr recordNormalTabBarGeometry:tabBar];
    } else if (!animActive) {
        [mgr recordNormalTabBarGeometry:tabBar];
        [mgr setTabBarCompact:YES tabBar:tabBar animated:NO forceReapply:YES];
    }

    gApplyingGTokStyle = NO;
}

static void LGFScheduleDeferredGTokEnforce(UIView *tabBar) {
    if (!tabBar) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastDeferredGTokTime < 0.04) return;
    gLastDeferredGTokTime = now;

    __weak UIView *weakTabBar = tabBar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *tb = weakTabBar;
        if (!tb || !tb.window) return;
        LGFEnforceGTokGlassStyle(tb);
        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *tb = weakTabBar;
        if (!tb || !tb.window) return;
        LGFEnforceGTokGlassStyle(tb);
        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
    });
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
    subLbl.text = @"Уменьшать панель при листании вниз и возвращать при листании вверх";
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

static void LGFHookObjectMethod(Class cls, SEL sel, id (^wrapper)(id selfObj, id origRet)) {
    if (!cls || !sel || !wrapper) return;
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
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "@@:";
        id block = ^id(__unsafe_unretained id selfObj) {
            id origRet = nil;
            if (superCls && superMethod) {
                struct objc_super sup = { selfObj, superCls };
                origRet = ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            }
            return copiedWrapper(selfObj, origRet);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjectPrePostMethod(Class cls,
                                       SEL sel,
                                       void (^preHook)(id selfObj),
                                       id (^postHook)(id selfObj, id origRet)) {
    if (!cls || !sel) return;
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
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "@@:";
        id block = ^id(__unsafe_unretained id selfObj) {
            if (copiedPre) copiedPre(selfObj);
            id origRet = nil;
            if (superCls && superMethod) {
                struct objc_super sup = { selfObj, superCls };
                origRet = ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            }
            return copiedPost ? copiedPost(selfObj, origRet) : origRet;
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookObjectWithBoolPrePostMethod(Class cls,
                                               SEL sel,
                                               void (^preHook)(id selfObj, BOOL arg),
                                               id (^postHook)(id selfObj, BOOL arg, id origRet)) {
    if (!cls || !sel) return;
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
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "@@:B";
        id block = ^id(__unsafe_unretained id selfObj, BOOL arg) {
            if (copiedPre) copiedPre(selfObj, arg);
            id origRet = nil;
            if (superCls && superMethod) {
                struct objc_super sup = { selfObj, superCls };
                origRet = ((id (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, sel, arg);
            }
            return copiedPost ? copiedPost(selfObj, arg, origRet) : origRet;
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolReturnMethod(Class cls, SEL sel, BOOL (^wrapper)(id selfObj, BOOL origRet)) {
    if (!cls || !sel || !wrapper) return;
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
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "B@:";
        id block = ^BOOL(__unsafe_unretained id selfObj) {
            BOOL origRet = NO;
            if (superCls && superMethod) {
                struct objc_super sup = { selfObj, superCls };
                origRet = ((BOOL (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, sel);
            }
            return copiedWrapper(selfObj, origRet);
        };
        class_addMethod(cls, sel, imp_implementationWithBlock(block), types);
    }
}

static void LGFHookBoolReturnObjArgMethod(Class cls, SEL sel, BOOL (^wrapper)(id selfObj, id arg, BOOL origRet)) {
    if (!cls || !sel || !wrapper) return;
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
        const char *types = superMethod ? method_getTypeEncoding(superMethod) : "B@:@";
        id block = ^BOOL(__unsafe_unretained id selfObj, __unsafe_unretained id arg) {
            BOOL origRet = NO;
            if (superCls && superMethod) {
                struct objc_super sup = { selfObj, superCls };
                origRet = ((BOOL (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&sup, sel, arg);
            }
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
                        if (CGRectContainsPoint(CGRectInset(profileRect, -6.0, -6.0), pt)) {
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

        // 1. TTKTabBar + TTKFakeTabBar hooks: keep GTok Liquid Glass applied & blur synced without flicker
        Class tabCls = gClsTTKTabBar ?: [UITabBar class];
        LGFHookVoidMethod(tabCls, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [[LGFEdgeBlurManager shared] noteTabBarSeen:v];
                LGFEnableProfileButtonGestures(v);
                LGFEnforceGTokGlassStyle(v);
                LGFScheduleDeferredGTokEnforce(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookVoidMethod(tabCls, @selector(layoutSubviews), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                LGFEnableProfileButtonGestures(v);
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
                LGFScheduleDeferredGTokEnforce(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
            }
        });

        LGFHookDoubleMethod(tabCls, @selector(setAlpha:), ^(id selfObj, CGFloat alpha) {
            UIView *v = (UIView *)selfObj;
            if (alpha >= 0.01 && v.window) {
                LGFEnforceGTokGlassStyle(v);
                [[LGFEdgeBlurManager shared] syncNowForTabBar:v];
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
                        LGFScheduleDeferredGTokEnforce(tb);
                        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
                    }
                }
            });

            LGFHookDoubleMethod(gClsTTKFakeTabBar, @selector(setAlpha:), ^(id selfObj, CGFloat alpha) {
                if (alpha >= 0.01) {
                    UIView *tb = [LGFEdgeBlurManager shared].cachedTabBar;
                    if (tb && tb.window) {
                        LGFEnforceGTokGlassStyle(tb);
                        [[LGFEdgeBlurManager shared] syncNowForTabBar:tb];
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
                                           if (tb && [origRet isKindOfClass:[UIView class]]) {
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
                                                   if (tb && [origRet isKindOfClass:[UIView class]]) {
                                                       LGFCloneGTokGlassFromTabBar(tb, (UIView *)origRet);
                                                   }
                                                   return origRet;
                                               });
        }

        // 2. Player hooks (invalidate portal source on window re-attach after Profile pop)
        LGFHookVoidMethod(gClsTTKFeedPlayerContainer, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
                LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
                if (mgr.currentPortalSource == v || mgr.lastLaidOutPlayer == v) {
                    mgr.currentPortalSource = nil;
                    mgr.lastLayoutApplied = NO;
                }
            }
        });

        LGFHookVoidMethod(gClsAWEVideoPlayerView, @selector(didMoveToWindow), ^(id selfObj) {
            UIView *v = (UIView *)selfObj;
            if (v.window) {
                [gAllPlayers addObject:v];
                LGFEdgeBlurManager *mgr = [LGFEdgeBlurManager shared];
                if (mgr.currentPortalSource == v || mgr.lastLaidOutPlayer == v) {
                    mgr.currentPortalSource = nil;
                    mgr.lastLayoutApplied = NO;
                }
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

        // 5. Account switch hooks (Double-tap Profile button to switch account)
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
