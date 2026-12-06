//
//  SpotifyLiquidGlass.m
//  Spotify++ 液体玻璃 (SpotifyLiquidGlass) v1.0.0
//
//  为运行于 iOS 26/27 (iPhone) 与 iPadOS 26/27 (iPad) 的 Spotify 客户端提供：
//  - 原生苹果液态玻璃（UIGlassEffect）统一质感：底部导航栏、迷你播放条、顶部筛选胶囊与悬浮「创建」卡片
//  - Apple Music 风格向下滚动折叠底栏交互（左主页圆钮 + 中置缩短播放条 + 右搜索圆钮）
//  - 跟随系统深色 / 浅色模式实时热切换的高对比度自适应双主题（含 Encore 矢量图标、歌单浅彩氛围头、全屏播放页与彩色卡片保护）
//  - 零第三方依赖（纯 Objective-C Runtime + UIKit），附带 iOS 26/27 SDK 兼容护盾与 EeveeSpotify 并发防闪退护盾
//
//  License: MIT
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - Structure-Only Diagnostic Log

static NSString *SLGLogFilePath(void) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = docs.firstObject ?: NSTemporaryDirectory();
    return [dir stringByAppendingPathComponent:@"SpotifyLiquidGlass.log"];
}

static void SLGLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSString *line = [NSString stringWithFormat:@"[SLG] %@\n", msg];
    NSLog(@"%@", line);

    static dispatch_queue_t logQueue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        logQueue = dispatch_queue_create("com.slg.log", DISPATCH_QUEUE_SERIAL);
        [@"" writeToFile:SLGLogFilePath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
    dispatch_async(logQueue, ^{
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:SLGLogFilePath()];
        if (!fh) {
            [line writeToFile:SLGLogFilePath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        [fh seekToEndOfFile];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (data) [fh writeData:data];
        [fh closeFile];
    });
}

#pragma mark - Associated Keys & Shared State

static char kSLGOwnTagKey;
static char kSLGTabGlassAttachedKey;
static char kSLGNPGlassAttachedKey;
static char kSLGNPKeepClearKey;      // Protects Mini Player & Glass Sheet containers from reverting to solid opaque fills
static char kSLGSheetGlassKey;
static char kSLGSheetStyledKey;
static char kSLGVCSheetTargetKey;

static CFTimeInterval gLastTouchBeganTime = 0;
static BOOL gLastTouchInTabBarZone = NO;
static BOOL gLastTouchInCreateTabZone = NO;
static CFTimeInterval gLastSheetDismissTime = 0;

static __weak UIView *gActiveNowPlayingHost = nil;
static __weak UITabBar *gActiveTabBar = nil;
static CGRect gCachedPlatterWinRect = { {0, 0}, {0, 0} };
static BOOL gDockCollapsed = NO;
static CFTimeInterval gLastDockToggleTime = 0;
static BOOL gCreateMenuPresented = NO;

// Adaptive System Light/Dark Theme State
static BOOL gIsLightTheme = NO;
static BOOL gSLGThemeApplying = NO;

static char kSLGOrigBgColorKey;
static char kSLGOrigLayerBgKey;
static char kSLGOrigTextColorKey;
static char kSLGOrigAttrTextKey;
static char kSLGOrigTintColorKey;
static char kSLGOrigBtnTitleColorKey;
static char kSLGOrigImageKey;
static char kSLGIsWhiteIconCacheKey;
static char kSLGOrigGradColorsKey;
static char kSLGOrigIconFgKey;
static char kSLGOrigIconActiveFgKey;
static Class gEncoreIconCls = Nil;

static void SLGSetDockCollapsed(BOOL collapsed, BOOL animated);
static void SLGUpdateCollapsedDockLayout(UIWindow *win);
static void SLGSetMiniPlayerHiddenForCreateMenu(BOOL hidden);
static void SLGRefreshThemeAcrossAllWindows(BOOL animated);
static void SLGApplyThemeToSingleView(UIView *v);
static void SLGInstallAdaptiveThemeHooks(void);

static void SLGMarkOwnView(UIView *v) {
    if (!v) return;
    objc_setAssociatedObject(v, &kSLGOwnTagKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL SLGIsMarkedOwnView(UIView *v) {
    if (!v) return NO;
    return [objc_getAssociatedObject(v, &kSLGOwnTagKey) boolValue];
}

static BOOL SLGIsInsideOwnView(UIView *v) {
    for (UIView *cur = v; cur; cur = cur.superview) {
        if (SLGIsMarkedOwnView(cur)) return YES;
    }
    return NO;
}

static BOOL SLGAncestorHasKey(UIView *v, const void *key) {
    for (UIView *cur = v.superview; cur; cur = cur.superview) {
        if (objc_getAssociatedObject(cur, key)) return YES;
    }
    return NO;
}

static void SLGProtectClearBackground(UIView *v) {
    if (!v || SLGIsInsideOwnView(v)) return;
    objc_setAssociatedObject(v, &kSLGNPKeepClearKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (v.layer) {
        objc_setAssociatedObject(v.layer, &kSLGNPKeepClearKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - Native Liquid Glass Helpers

static BOOL SLGSupportsLiquidGlass(void) {
    static BOOL supported = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = NSClassFromString(@"UIGlassEffect");
        supported = (cls != Nil && [cls respondsToSelector:@selector(effectWithStyle:)]);
    });
    return supported;
}

static UIUserInterfaceStyle SLGCurrentSystemInterfaceStyle(void) {
    // UIScreen.mainScreen.traitCollection always reflects the true OS-level Light/Dark setting
    UIUserInterfaceStyle screenStyle = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    if (screenStyle != UIUserInterfaceStyleUnspecified) {
        return screenStyle;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
                return ws.traitCollection.userInterfaceStyle;
            }
        }
    }
    return UIUserInterfaceStyleDark;
}

static inline UIUserInterfaceStyle SLGTargetInterfaceStyle(void) {
    return gIsLightTheme ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

static BOOL SLGTabBarHasNativeLiquidGlass(UITabBar *tabBar) {
    if (!tabBar) return NO;
    __block BOOL foundNativeGlass = NO;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:tabBar];
    while (q.count > 0 && !foundNativeGlass) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if (SLGIsMarkedOwnView(cur)) continue;
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"Platter"] ||
            [cls containsString:@"Glass"] ||
            [cls containsString:@"Liquid"] ||
            [cls containsString:@"FloatingTabBar"] ||
            [cls containsString:@"TabBarPlatter"]) {
            foundNativeGlass = YES;
            break;
        }
        if ([cur isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffect *eff = ((UIVisualEffectView *)cur).effect;
            if (eff && [NSStringFromClass(eff.class) containsString:@"Glass"]) {
                foundNativeGlass = YES;
                break;
            }
        }
        for (UIView *sub in cur.subviews) {
            [q addObject:sub];
        }
    }
    return foundNativeGlass;
}

static UIVisualEffect *SLGCreateGlassEffect(NSInteger style, BOOL interactive, UIColor * _Nullable tintColor) {
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls && [glassCls respondsToSelector:@selector(effectWithStyle:)]) {
        id (*msgSendEffect)(id, SEL, NSInteger) = (id (*)(id, SEL, NSInteger))objc_msgSend;
        id effect = msgSendEffect(glassCls, @selector(effectWithStyle:), style);
        if (effect) {
            if ([effect respondsToSelector:@selector(setInteractive:)]) {
                void (*msgSendBool)(id, SEL, BOOL) = (void (*)(id, SEL, BOOL))objc_msgSend;
                msgSendBool(effect, @selector(setInteractive:), interactive);
            }
            if (tintColor && [effect respondsToSelector:@selector(setTintColor:)]) {
                void (*msgSendColor)(id, SEL, UIColor *) = (void (*)(id, SEL, UIColor *))objc_msgSend;
                msgSendColor(effect, @selector(setTintColor:), tintColor);
            }
            return (UIVisualEffect *)effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
}

// Pure untinted Liquid Glass (tintColor = nil) matches Apple's native UITabBarItemPlatterView!
static UIColor * _Nullable SLGUnifiedFrostedGlassTint(void) {
    return nil;
}

static UIView * _Nullable SLGFindNativeTabBarPlatterViewInWindow(UIWindow *win);
static void SLGForEachView(UIView *root, void (^block)(UIView *v, BOOL *stop));

static UIVisualEffect *SLGCreateTabBarMatchedGlassEffect(UIWindow * _Nullable win, UIUserInterfaceStyle * _Nullable outStyle, BOOL * _Nullable outCloned) {
    UIUserInterfaceStyle matchedStyle = SLGTargetInterfaceStyle();
    UIVisualEffect *cloned = nil;

    UIView *platter = SLGFindNativeTabBarPlatterViewInWindow(win);
    if (platter) {
        __block UIVisualEffect *nativeEff = nil;
        if ([platter isKindOfClass:UIVisualEffectView.class]) {
            nativeEff = ((UIVisualEffectView *)platter).effect;
        } else if ([platter respondsToSelector:@selector(effect)]) {
            id e = ((id (*)(id, SEL))objc_msgSend)(platter, @selector(effect));
            if ([e isKindOfClass:UIVisualEffect.class]) nativeEff = (UIVisualEffect *)e;
        }
        if (!nativeEff) {
            SLGForEachView(platter, ^(UIView *sub, BOOL *stop) {
                if ([sub isKindOfClass:UIVisualEffectView.class]) {
                    UIVisualEffect *e = ((UIVisualEffectView *)sub).effect;
                    if (e && [NSStringFromClass(e.class) containsString:@"Glass"]) {
                        nativeEff = e;
                        *stop = YES;
                    }
                }
            });
        }
        if (nativeEff) {
            cloned = [nativeEff copy];
        }
    }

    if (outStyle) *outStyle = matchedStyle;
    if (outCloned) *outCloned = (cloned != nil);
    return cloned ?: SLGCreateGlassEffect(0 /* UIGlassEffectStyleRegular */, YES, nil);
}

static void SLGApplyCornerShape(UIView *view, CGFloat radius, BOOL capsule) {
    if (!view) return;
    Class configCls = NSClassFromString(@"UICornerConfiguration");
    Class radiusCls = NSClassFromString(@"UICornerRadius");
    id shape = nil;

    if (configCls && [view respondsToSelector:@selector(setCornerConfiguration:)]) {
        if (capsule && [configCls respondsToSelector:@selector(capsuleConfiguration)]) {
            id (*msgSendCap)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
            shape = msgSendCap(configCls, @selector(capsuleConfiguration));
        } else if ([configCls respondsToSelector:@selector(configurationWithUniformRadius:)] &&
                   radiusCls && [radiusCls respondsToSelector:@selector(fixedRadius:)]) {
            id (*msgSendRad)(id, SEL, CGFloat) = (id (*)(id, SEL, CGFloat))objc_msgSend;
            id rObj = msgSendRad(radiusCls, @selector(fixedRadius:), radius);
            if (rObj) {
                id (*msgSendCfg)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
                shape = msgSendCfg(configCls, @selector(configurationWithUniformRadius:), rObj);
            }
        }
    }

    if (shape) {
        void (*msgSendSetCfg)(id, SEL, id) = (void (*)(id, SEL, id))objc_msgSend;
        msgSendSetCfg(view, @selector(setCornerConfiguration:), shape);
        view.clipsToBounds = NO;
    } else {
        view.layer.cornerRadius = capsule ? (view.bounds.size.height * 0.5) : radius;
        view.layer.cornerCurve = kCACornerCurveContinuous;
        view.clipsToBounds = YES;
    }
}

static UIVisualEffectView *SLGCreateGlassPane(NSInteger style, BOOL interactive, UIColor * _Nullable tintColor) {
    UIVisualEffectView *pane = [[UIVisualEffectView alloc] initWithEffect:SLGCreateGlassEffect(style, interactive, tintColor)];
    pane.userInteractionEnabled = NO;
    pane.overrideUserInterfaceStyle = SLGTargetInterfaceStyle();
    pane.layer.zPosition = -1;
    SLGMarkOwnView(pane);
    return pane;
}

#pragma mark - View & Color Utilities

static void SLGForEachView(UIView *root, void (^block)(UIView *v, BOOL *stop)) {
    if (!root || !block) return;
    BOOL stop = NO;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0 && !stop) {
        UIView *cur = queue.firstObject;
        [queue removeObjectAtIndex:0];
        block(cur, &stop);
        if (stop) break;
        for (UIView *sub in cur.subviews) {
            [queue addObject:sub];
        }
    }
}

static BOOL SLGIsColorVisible(UIColor * _Nullable color, CGFloat *outR, CGFloat *outG, CGFloat *outB, CGFloat *outA) {
    if (!color) return NO;
    // Resolve dynamic system colors safely so light/dark mappings always inspect real RGBA values
    if (@available(iOS 13.0, *)) {
        UITraitCollection *tc = [UITraitCollection traitCollectionWithUserInterfaceStyle:SLGTargetInterfaceStyle()];
        UIColor *resolved = [color resolvedColorWithTraitCollection:tc];
        if (resolved) color = resolved;
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (outR) *outR = r;
        if (outG) *outG = g;
        if (outB) *outB = b;
        if (outA) *outA = a;
        return a > 0.04;
    }
    CGFloat w = 0;
    if ([color getWhite:&w alpha:&a]) {
        if (outR) *outR = w;
        if (outG) *outG = w;
        if (outB) *outB = w;
        if (outA) *outA = a;
        return a > 0.04;
    }
    return NO;
}

static BOOL SLGIsSpotifyGreen(UIColor * _Nullable color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(color, &r, &g, &b, &a)) return NO;
    return (g > 0.50 && g > r * 1.35 && g > b * 1.25);
}

static BOOL SLGColorsArrayHasSpotifyGreen(NSArray * _Nullable colors) {
    for (id obj in colors) {
        CGColorRef cg = (__bridge CGColorRef)obj;
        if (cg && SLGIsSpotifyGreen([UIColor colorWithCGColor:cg])) return YES;
    }
    return NO;
}

static BOOL SLGViewHasSpotifyGreenFill(UIView *v) {
    if (!v) return NO;
    if (SLGIsSpotifyGreen(v.backgroundColor)) return YES;
    if (v.layer.backgroundColor && SLGIsSpotifyGreen([UIColor colorWithCGColor:v.layer.backgroundColor])) return YES;
    if ([v.layer isKindOfClass:CAGradientLayer.class] && SLGColorsArrayHasSpotifyGreen(((CAGradientLayer *)v.layer).colors)) return YES;
    UIColor *origBg = objc_getAssociatedObject(v, &kSLGOrigBgColorKey);
    if (SLGIsSpotifyGreen(origBg)) return YES;
    for (CALayer *sl in v.layer.sublayers) {
        if (sl.opacity < 0.05f || sl.hidden) continue;
        if (sl.backgroundColor && SLGIsSpotifyGreen([UIColor colorWithCGColor:sl.backgroundColor])) return YES;
        if ([sl isKindOfClass:CAGradientLayer.class] && SLGColorsArrayHasSpotifyGreen(((CAGradientLayer *)sl).colors)) return YES;
    }
    for (UIView *sub in v.subviews) {
        if (SLGIsInsideOwnView(sub) || sub.hidden || sub.alpha < 0.05) continue;
        if (SLGIsSpotifyGreen(sub.backgroundColor)) return YES;
        if (sub.layer.backgroundColor && SLGIsSpotifyGreen([UIColor colorWithCGColor:sub.layer.backgroundColor])) return YES;
        if ([sub.layer isKindOfClass:CAGradientLayer.class] && SLGColorsArrayHasSpotifyGreen(((CAGradientLayer *)sub.layer).colors)) return YES;
        for (CALayer *sl in sub.layer.sublayers) {
            if (sl.opacity < 0.05f || sl.hidden) continue;
            if ([sl isKindOfClass:CAGradientLayer.class] && SLGColorsArrayHasSpotifyGreen(((CAGradientLayer *)sl).colors)) return YES;
        }
    }
    return NO;
}

static BOOL SLGIsDarkNeutralSurfaceColor(UIColor * _Nullable color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(color, &r, &g, &b, &a)) return NO;
    if (a < 0.25) return NO;
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    return (maxC <= 0.30 && (maxC - minC) <= 0.09);
}

static void SLGStripDarkBackgrounds(UIView *root, BOOL hideGradients, BOOL protectFromRevert) {
    SLGForEachView(root, ^(UIView *v, BOOL *stop) {
        if (SLGIsInsideOwnView(v)) return;
        if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
        if (SLGIsSpotifyGreen(v.backgroundColor)) return;
        if (v.bounds.size.height > 0 && v.bounds.size.height <= 6.0) return;

        // Protect all container surfaces inside Mini Player so swipe-to-skip track color updates never paint solid fills back!
        if (protectFromRevert && ![v isKindOfClass:UIButton.class] && ![v isKindOfClass:UIControl.class]) {
            CGSize s = v.bounds.size;
            BOOL isCardOrContainer = (s.width >= 120.0 && s.height >= 28.0) || (v == root);
            if (isCardOrContainer) {
                SLGProtectClearBackground(v);
            }
        }

        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (SLGIsColorVisible(v.backgroundColor, &r, &g, &b, &a)) {
            v.backgroundColor = UIColor.clearColor;
            if (protectFromRevert) SLGProtectClearBackground(v);
        }
        if (v.layer.backgroundColor) {
            UIColor *lc = [UIColor colorWithCGColor:v.layer.backgroundColor];
            if (!SLGIsSpotifyGreen(lc) && SLGIsColorVisible(lc, &r, &g, &b, &a)) {
                v.layer.backgroundColor = NULL;
                if (protectFromRevert) SLGProtectClearBackground(v);
            }
        }
        if (hideGradients) {
            if ([v.layer isKindOfClass:CAGradientLayer.class]) {
                v.layer.opacity = 0.0f;
            }
            for (CALayer *sub in v.layer.sublayers) {
                if ([sub isKindOfClass:CAGradientLayer.class]) {
                    sub.opacity = 0.0f;
                }
            }
        }
    });
}

#pragma mark - Native TabBar Platter Geometry & Diagnostics

static char kUITabGlassKey;
static char kUITabPillKey;
static char kUITabRimKey;
static char kUITabLastIndexKey;
static char kUITabLoggedKey;

static UIView * _Nullable SLGFindNativeTabBarPlatterViewInWindow(UIWindow *win) {
    if (!win) return nil;
    __block UIView *found = nil;

    SLGForEachView(win, ^(UIView *v, BOOL *stop) {
        if (![v isKindOfClass:UITabBar.class] || v.hidden || v.alpha < 0.05) return;
        UITabBar *tabBar = (UITabBar *)v;
        CGRect tbWin = [win convertRect:tabBar.bounds fromView:tabBar];
        if (CGRectGetMidY(tbWin) < win.bounds.size.height * 0.55) return;

        SLGForEachView(tabBar, ^(UIView *sub, BOOL *stopSub) {
            if (SLGIsMarkedOwnView(sub) || sub.hidden || sub.alpha < 0.05) return;
            NSString *cls = NSStringFromClass(sub.class);
            if ([cls containsString:@"_UITabBarItemPlatterView"] ||
                [cls containsString:@"_UITabBarPlatterView"]) {
                CGRect r = [win convertRect:sub.bounds fromView:sub];
                if (r.size.width >= 200.0 && r.size.height >= 40.0) {
                    found = sub;
                    *stopSub = YES;
                }
            }
        });
        if (found) *stop = YES;
    });
    return found;
}

static CGRect SLGFindTabBarPlatterRectInWindow(UIWindow *win) {
    if (!win) return CGRectNull;
    // When collapsed (tabBar.alpha == 0), return the last known un-transformed expanded platter rect!
    if (gDockCollapsed && gCachedPlatterWinRect.size.width >= 200.0 &&
        fabs(gCachedPlatterWinRect.origin.x * 2.0 + gCachedPlatterWinRect.size.width - win.bounds.size.width) < 60.0) {
        return gCachedPlatterWinRect;
    }

    UIView *platter = SLGFindNativeTabBarPlatterViewInWindow(win);
    if (platter) {
        CGRect r = [win convertRect:platter.bounds fromView:platter];
        if (!gDockCollapsed && r.size.width >= 200.0) {
            gCachedPlatterWinRect = r;
        }
        return r;
    }

    __block CGRect foundRect = CGRectNull;
    SLGForEachView(win, ^(UIView *v, BOOL *stop) {
        if (![v isKindOfClass:UITabBar.class] || v.hidden || v.alpha < 0.05) return;
        UITabBar *tabBar = (UITabBar *)v;
        CGRect tbWin = [win convertRect:tabBar.bounds fromView:tabBar];
        if (CGRectGetMidY(tbWin) < win.bounds.size.height * 0.55) return;
        UIView *customGlass = objc_getAssociatedObject(tabBar, &kUITabGlassKey);
        if (customGlass && !customGlass.hidden && customGlass.bounds.size.width >= 200.0) {
            foundRect = [win convertRect:customGlass.bounds fromView:customGlass];
            *stop = YES;
        }
    });
    if (!CGRectIsNull(foundRect) && !gDockCollapsed) {
        gCachedPlatterWinRect = foundRect;
    }
    return CGRectIsNull(foundRect) && gCachedPlatterWinRect.size.width >= 200.0 ? gCachedPlatterWinRect : foundRect;
}

static void SLGNormalizeTabBarItemIcons(UITabBar *tabBar) {
    if (!tabBar) return;
    // Spotify provides pre-rendered white UIImageRenderingModeAlwaysOriginal icons for selected/normal TabBarItems,
    // which turn invisible white-on-white in Light Mode! Converting them to AlwaysTemplate lets UITabBarAppearance tint them crisply in BOTH modes.
    for (UITabBarItem *item in tabBar.items) {
        if (item.image && item.image.renderingMode != UIImageRenderingModeAlwaysTemplate) {
            item.image = [item.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        if (item.selectedImage && item.selectedImage.renderingMode != UIImageRenderingModeAlwaysTemplate) {
            item.selectedImage = [item.selectedImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
    }
}

static void SLGCleanTabBarAppearanceForNativeGlass(UITabBar *tabBar) {
    if (!tabBar) return;
    SLGNormalizeTabBarItemIcons(tabBar);

    static char kCleanedThemeKey;
    NSNumber *targetThemeNum = @(gIsLightTheme ? 1 : 2);
    if ([objc_getAssociatedObject(tabBar, &kCleanedThemeKey) isEqual:targetThemeNum]) return;
    objc_setAssociatedObject(tabBar, &kCleanedThemeKey, targetThemeNum, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    tabBar.backgroundColor = nil;
    tabBar.barTintColor = nil;
    tabBar.backgroundImage = nil;
    tabBar.shadowImage = nil;
    tabBar.translucent = YES;

    UITabBarAppearance *app = [[UITabBarAppearance alloc] init];
    [app configureWithDefaultBackground];
    app.backgroundColor = nil;
    app.backgroundImage = nil;
    app.shadowColor = nil;
    app.shadowImage = nil;

    UIColor *selColor = gIsLightTheme ? [UIColor colorWithWhite:0.05 alpha:1.0] : UIColor.whiteColor;
    UIColor *normColor = gIsLightTheme ? [UIColor colorWithWhite:0.28 alpha:0.90] : [UIColor colorWithWhite:1.0 alpha:0.65];

    // Preserve Apple's native iOS 27 Floating TabBar font metrics (do NOT override NSFontAttributeName, which causes initial selected "主页" to truncate to "..."!)
    app.stackedLayoutAppearance.selected.iconColor = selColor;
    app.stackedLayoutAppearance.selected.titleTextAttributes = @{NSForegroundColorAttributeName: selColor};
    app.stackedLayoutAppearance.normal.iconColor = normColor;
    app.stackedLayoutAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: normColor};

    app.inlineLayoutAppearance.selected.iconColor = selColor;
    app.inlineLayoutAppearance.selected.titleTextAttributes = @{NSForegroundColorAttributeName: selColor};
    app.inlineLayoutAppearance.normal.iconColor = normColor;
    app.inlineLayoutAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: normColor};

    app.compactInlineLayoutAppearance.selected.iconColor = selColor;
    app.compactInlineLayoutAppearance.selected.titleTextAttributes = @{NSForegroundColorAttributeName: selColor};
    app.compactInlineLayoutAppearance.normal.iconColor = normColor;
    app.compactInlineLayoutAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: normColor};

    tabBar.standardAppearance = app;
    if (@available(iOS 15.0, *)) {
        tabBar.scrollEdgeAppearance = app;
    }
    // Force iOS 27 Floating TabBar labels to truly re-measure (setting identical string is a UIKit no-op!)
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UITabBarItem *item in tabBar.items) {
        NSString *t = item.title;
        if (t.length > 0) {
            item.title = nil;
            item.title = t;
        }
    }
    [CATransaction commit];
    [tabBar setNeedsLayout];
    __weak UITabBar *weakTB = tabBar;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UITabBar *tb = weakTB;
        if (!tb) return;
        SLGForEachView(tb, ^(UIView *sv, BOOL *stopS) {
            if ([sv isKindOfClass:UILabel.class]) {
                UILabel *lbl = (UILabel *)sv;
                if (lbl.text.length > 0 && lbl.text.length <= 6) {
                    lbl.adjustsFontSizeToFitWidth = YES;
                    lbl.minimumScaleFactor = 0.85;
                    [lbl sizeToFit];
                }
            }
        });
        [tb setNeedsLayout];
    });
}

static void SLGLogTabBarHierarchyOnce(UITabBar *tabBar, NSString *modeLabel) {
    static char kTabDumpKey;
    if (objc_getAssociatedObject(tabBar, &kTabDumpKey)) return;
    objc_setAssociatedObject(tabBar, &kTabDumpKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSMutableString *out = [NSMutableString stringWithFormat:@"TabBar Dump [%@] bounds=(%.0fx%.0f):\n",
                            modeLabel, tabBar.bounds.size.width, tabBar.bounds.size.height];
    for (UIView *sub in tabBar.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        [out appendFormat:@"  sub: %@ (%.0f,%.0f %.0fx%.0f) a=%.2f h=%d\n",
         cls, sub.frame.origin.x, sub.frame.origin.y, sub.frame.size.width, sub.frame.size.height, sub.alpha, sub.hidden];
        if ([cls containsString:@"Platter"]) {
            // Inspect native platter superclass, style & deep visual effect for 100% material parity
            [out appendFormat:@"    platterInfo: super=%@ uiStyle=%ld override=%ld bg=%@ isVEV=%d\n",
             NSStringFromClass(sub.superclass),
             (long)sub.traitCollection.userInterfaceStyle,
             (long)sub.overrideUserInterfaceStyle,
             sub.backgroundColor ? sub.backgroundColor.description : @"nil",
             [sub isKindOfClass:UIVisualEffectView.class]];
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                UIVisualEffect *pe = ((UIVisualEffectView *)sub).effect;
                [out appendFormat:@"    platterEffect: %@\n", pe ? pe.description : @"nil"];
            }
            __block int vevCount = 0;
            SLGForEachView(sub, ^(UIView *desc, BOOL *stopDesc) {
                if (desc == sub) return;
                if ([desc isKindOfClass:UIVisualEffectView.class] && vevCount++ < 6) {
                    UIVisualEffect *de = ((UIVisualEffectView *)desc).effect;
                    [out appendFormat:@"    descVEV: %@ (%.0f,%.0f %.0fx%.0f) style=%ld effect=%@\n",
                     NSStringFromClass(desc.class), desc.frame.origin.x, desc.frame.origin.y,
                     desc.frame.size.width, desc.frame.size.height,
                     (long)desc.traitCollection.userInterfaceStyle, de ? de.description : @"nil"];
                }
            });
            for (CALayer *l in sub.layer.sublayers) {
                [out appendFormat:@"    platterLayer: %@ (%.0fx%.0f) op=%.2f sub=%lu filters=%@\n",
                 NSStringFromClass(l.class), l.frame.size.width, l.frame.size.height,
                 l.opacity, (unsigned long)l.sublayers.count,
                 l.filters.count > 0 ? l.filters.description : @"[]"];
                for (CALayer *sl in l.sublayers) {
                    [out appendFormat:@"      subL: %@ (%.0fx%.0f) op=%.2f bg=%d comp=%@ filters=%lu\n",
                     NSStringFromClass(sl.class), sl.frame.size.width, sl.frame.size.height,
                     sl.opacity, sl.backgroundColor != NULL,
                     sl.compositingFilter ? [sl.compositingFilter description] : @"nil",
                     (unsigned long)sl.filters.count];
                }
            }
        }
    }
    SLGLog(@"%@", out);
}

#pragma mark - Strip Spotify's Opaque Bottom Black Curtains

static void SLGClearBottomObstructionsForTabBar(UIView *tabBar) {
    if (!tabBar || !tabBar.window) return;
    UIWindow *win = tabBar.window;
    CGRect tabWinRect = [win convertRect:tabBar.bounds fromView:tabBar];
    CGFloat bottomZoneY = tabWinRect.origin.y - 80.0;

    UIView *ancestor = tabBar.superview;
    int depth = 0;
    while (ancestor && depth++ < 4) {
        for (UIView *sib in ancestor.subviews) {
            if (sib == tabBar || SLGIsInsideOwnView(sib)) continue;
            NSString *cls = NSStringFromClass(sib.class);

            CGRect sibWin = [win convertRect:sib.bounds fromView:sib];
            BOOL isBottomBand = (sibWin.origin.y >= bottomZoneY && sibWin.size.height <= 200.0 && sibWin.size.width >= tabWinRect.size.width * 0.8);

            if ([cls containsString:@"Gradient"] || [sib.layer isKindOfClass:CAGradientLayer.class]) {
                if (isBottomBand) {
                    sib.alpha = 0.0;
                }
            } else if (isBottomBand && sib.subviews.count <= 2 &&
                       ![cls containsString:@"NowPlaying"] &&
                       ![cls containsString:@"TabBar"]) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if (SLGIsColorVisible(sib.backgroundColor, &r, &g, &b, &a) && r < 0.12 && g < 0.12 && b < 0.12) {
                    sib.backgroundColor = UIColor.clearColor;
                }
                for (CALayer *l in sib.layer.sublayers) {
                    if ([l isKindOfClass:CAGradientLayer.class]) {
                        l.opacity = 0.0f;
                    }
                }
            } else if ([cls containsString:@"TabBarBackground"]) {
                sib.backgroundColor = UIColor.clearColor;
                for (CALayer *l in sib.layer.sublayers) {
                    if ([l isKindOfClass:CAGradientLayer.class]) {
                        l.opacity = 0.0f;
                    }
                }
                for (UIView *child in sib.subviews) {
                    if (SLGIsInsideOwnView(child)) continue;
                    CGRect cw = [win convertRect:child.bounds fromView:child];
                    if (cw.origin.y >= bottomZoneY && cw.size.height <= 200.0 &&
                        ([NSStringFromClass(child.class) containsString:@"Gradient"] ||
                         [child.layer isKindOfClass:CAGradientLayer.class] ||
                         child.subviews.count == 0)) {
                        child.alpha = 0.0;
                    }
                }
            }
        }
        ancestor = ancestor.superview;
    }

    SLGForEachView(win, ^(UIView *v, BOOL *stop) {
        if ([v isKindOfClass:UIScrollView.class] && ![v isKindOfClass:UITextView.class]) {
            UIScrollView *sv = (UIScrollView *)v;
            if (sv.bounds.size.height > win.bounds.size.height * 0.5 && sv.bounds.size.width > win.bounds.size.width * 0.6) {
                if (sv.clipsToBounds) {
                    CGRect svWin = [win convertRect:sv.bounds fromView:sv];
                    if (CGRectGetMaxY(svWin) >= tabWinRect.origin.y - 8.0 && CGRectGetMaxY(svWin) < win.bounds.size.height - 20.0) {
                        sv.clipsToBounds = NO;
                    }
                }
            }
        }
    });
}

#pragma mark - 1A. Native UITabBar Liquid Glass

static void SLGStyleNowPlayingBar(UIView *barHost);

static NSArray<UIView *> *SLGTabBarButtonsIn(UITabBar *tabBar) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *sub in tabBar.subviews) {
        if (SLGIsMarkedOwnView(sub)) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"UITabBarButton"] && !sub.hidden && sub.bounds.size.width > 16) {
            [buttons addObject:sub];
        }
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(a.frame.origin.x) compare:@(b.frame.origin.x)];
    }];
    return buttons;
}

static NSInteger SLGActiveIndexForUITabBar(UITabBar *tabBar, NSArray<UIView *> *buttons) {
    if (tabBar.selectedItem && tabBar.items.count > 0) {
        NSUInteger idx = [tabBar.items indexOfObject:tabBar.selectedItem];
        if (idx != NSNotFound && idx < buttons.count) {
            return (NSInteger)idx;
        }
    }
    for (NSUInteger i = 0; i < buttons.count; i++) {
        __block BOOL bright = NO;
        SLGForEachView(buttons[i], ^(UIView *v, BOOL *stop) {
            if ([v isKindOfClass:UILabel.class]) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if (SLGIsColorVisible(((UILabel *)v).textColor, &r, &g, &b, &a) && MIN(r, MIN(g, b)) > 0.90) {
                    bright = YES;
                    *stop = YES;
                }
            }
        });
        if (bright) return (NSInteger)i;
    }
    return buttons.count > 0 ? 0 : NSNotFound;
}

static void SLGStyleUITabBar(UITabBar *tabBar) {
    if (!tabBar || !tabBar.window) return;
    if (tabBar.bounds.size.width < 120 || tabBar.bounds.size.height < 36) return;

    @try {
        // Keep UIWindow unspecified so traitCollectionDidChange: fires live when user toggles iOS Light/Dark Mode!
        if (tabBar.window.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            tabBar.window.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        }
        UIUserInterfaceStyle targetStyle = SLGTargetInterfaceStyle();
        if (tabBar.superview && tabBar.superview.overrideUserInterfaceStyle != targetStyle) {
            tabBar.superview.overrideUserInterfaceStyle = targetStyle;
        }
        tabBar.overrideUserInterfaceStyle = targetStyle;
        tabBar.tintColor = gIsLightTheme ? [UIColor colorWithWhite:0.06 alpha:1.0] : UIColor.whiteColor;
        tabBar.unselectedItemTintColor = gIsLightTheme ? [UIColor colorWithWhite:0.32 alpha:0.85] : [UIColor colorWithWhite:1.0 alpha:0.72];

        SLGClearBottomObstructionsForTabBar(tabBar);
        SLGCleanTabBarAppearanceForNativeGlass(tabBar);

        gActiveTabBar = tabBar;
        if (SLGTabBarHasNativeLiquidGlass(tabBar)) {
            // Auto-restore Mini Player if CreateMenu was dismissed via swipe-down without triggering dismissViewControllerAnimated:
            if (gCreateMenuPresented && tabBar.window.rootViewController.presentedViewController == nil) {
                SLGSetMiniPlayerHiddenForCreateMenu(NO);
            }
            if (!gDockCollapsed) {
                // Keep cached platter frame fresh when expanded
                SLGFindTabBarPlatterRectInWindow(tabBar.window);
            }
            SLGUpdateCollapsedDockLayout(tabBar.window);
            UIVisualEffectView *oldCustom = objc_getAssociatedObject(tabBar, &kUITabGlassKey);
            if (oldCustom) oldCustom.hidden = YES;
            UIView *oldPill = objc_getAssociatedObject(tabBar, &kUITabPillKey);
            if (oldPill) oldPill.hidden = YES;
            UIView *oldRim = objc_getAssociatedObject(tabBar, &kUITabRimKey);
            if (oldRim) oldRim.hidden = YES;

            for (UIView *sub in tabBar.subviews) {
                if (SLGIsMarkedOwnView(sub)) continue;
                NSString *cls = NSStringFromClass(sub.class);
                if ([cls containsString:@"Platter"] || [cls containsString:@"Glass"] ||
                    [cls containsString:@"Liquid"] || [cls containsString:@"Button"] ||
                    [cls hasPrefix:@"_UITabBar"]) {
                    if (sub.overrideUserInterfaceStyle != targetStyle) {
                        sub.overrideUserInterfaceStyle = targetStyle;
                    }
                    continue;
                }
                if ([cls containsString:@"SPT"] || [cls containsString:@"Gradient"] || [sub.layer isKindOfClass:CAGradientLayer.class]) {
                    sub.alpha = 0.0;
                    for (UIView *child in sub.subviews) {
                        if ([NSStringFromClass(child.class) containsString:@"Background"] ||
                            [NSStringFromClass(child.class) containsString:@"Gradient"]) {
                            child.alpha = 0.0;
                        }
                    }
                }
            }

            if (!objc_getAssociatedObject(tabBar, &kUITabLoggedKey)) {
                objc_setAssociatedObject(tabBar, &kUITabLoggedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                SLGLog(@"UITabBar v8: Native Apple Liquid Glass active!");
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    SLGLogTabBarHierarchyOnce(tabBar, @"native");
                    // Re-sync Mini Player width once native platter has finished its first layout pass
                    if (gActiveNowPlayingHost) {
                        SLGStyleNowPlayingBar(gActiveNowPlayingHost);
                    }
                });
            }
            return;
        }

        // Legacy SDK fallback
        tabBar.backgroundColor = UIColor.clearColor;
        tabBar.barTintColor = UIColor.clearColor;
        tabBar.translucent = YES;
        tabBar.clipsToBounds = NO;

        for (UIView *sub in tabBar.subviews) {
            if (SLGIsMarkedOwnView(sub)) continue;
            NSString *cls = NSStringFromClass(sub.class);
            if ([cls containsString:@"BarBackground"] ||
                [cls containsString:@"Backdrop"] ||
                [cls containsString:@"Shadow"] ||
                ([sub isKindOfClass:UIImageView.class] && sub.bounds.size.height <= 2.0)) {
                sub.alpha = 0.0;
            }
        }

        NSArray<UIView *> *buttons = SLGTabBarButtonsIn(tabBar);
        if (buttons.count < 2) return;

        BOOL isWide = (tabBar.bounds.size.width >= 520.0);
        CGFloat safeBottom = tabBar.safeAreaInsets.bottom;

        CGFloat capsuleHeight = 62.0;
        CGFloat horizontalMargin = isWide ? 24.0 : 21.0;
        CGFloat capsuleMinX = horizontalMargin;
        CGFloat capsuleWidth = tabBar.bounds.size.width - horizontalMargin * 2.0;

        if (isWide) {
            CGRect btnUnion = CGRectNull;
            for (UIView *b in buttons) btnUnion = CGRectUnion(btnUnion, b.frame);
            if (!CGRectIsNull(btnUnion) && btnUnion.size.width > 120) {
                capsuleMinX = MAX(18.0, btnUnion.origin.x - 18.0);
                CGFloat maxX = MIN(tabBar.bounds.size.width - 18.0, CGRectGetMaxX(btnUnion) + 18.0);
                capsuleWidth = maxX - capsuleMinX;
            }
        } else {
            CGFloat innerPad = 10.0;
            CGFloat availW = capsuleWidth - innerPad * 2.0;
            CGFloat slotW = availW / (CGFloat)buttons.count;
            CGFloat btnTop = 6.0;
            for (NSUInteger i = 0; i < buttons.count; i++) {
                UIView *btn = buttons[i];
                CGFloat btnH = MIN(MAX(btn.frame.size.height, 46.0), 50.0);
                CGRect targetBtn = CGRectMake(capsuleMinX + innerPad + slotW * (CGFloat)i, btnTop, slotW, btnH);
                if (fabs(btn.frame.origin.x - targetBtn.origin.x) > 0.5 ||
                    fabs(btn.frame.size.width - targetBtn.size.width) > 0.5 ||
                    fabs(btn.frame.origin.y - targetBtn.origin.y) > 0.5) {
                    btn.frame = targetBtn;
                }
            }
        }

        CGRect firstBtn = buttons.firstObject.frame;
        CGFloat capsuleY = CGRectGetMidY(firstBtn) - capsuleHeight * 0.5;
        CGFloat bottomLimit = tabBar.bounds.size.height - (safeBottom > 0 ? MAX(safeBottom - 14.0, 6.0) : 6.0);
        if (capsuleY + capsuleHeight > bottomLimit) capsuleY = bottomLimit - capsuleHeight;
        if (capsuleY < -4.0) capsuleY = -2.0;

        CGRect capsuleFrame = CGRectMake(capsuleMinX, capsuleY, capsuleWidth, capsuleHeight);

        UIVisualEffectView *glass = objc_getAssociatedObject(tabBar, &kUITabGlassKey);
        if (!glass) {
            glass = SLGCreateGlassPane(0 /* Regular */, YES, SLGUnifiedFrostedGlassTint());
            objc_setAssociatedObject(tabBar, &kUITabGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        glass.hidden = NO;
        if (glass.superview != tabBar) {
            [tabBar insertSubview:glass atIndex:0];
        }
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        if (!CGRectEqualToRect(glass.frame, capsuleFrame)) {
            glass.frame = capsuleFrame;
        }
        SLGApplyCornerShape(glass, capsuleHeight * 0.5, YES);

        NSInteger activeIdx = SLGActiveIndexForUITabBar(tabBar, buttons);
        UIView *pill = objc_getAssociatedObject(tabBar, &kUITabPillKey);
        if (!pill) {
            pill = [[UIView alloc] initWithFrame:CGRectZero];
            pill.userInteractionEnabled = NO;
            pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
            pill.layer.borderWidth = 0.5;
            pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
            pill.layer.zPosition = -0.5;
            SLGMarkOwnView(pill);
            objc_setAssociatedObject(tabBar, &kUITabPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (pill.superview != tabBar) {
            [tabBar insertSubview:pill aboveSubview:glass];
        }

        if (activeIdx != NSNotFound && activeIdx < (NSInteger)buttons.count) {
            UIView *activeBtn = buttons[activeIdx];
            CGFloat pillH = capsuleHeight - 10.0;
            CGFloat pillW = MIN(MAX(activeBtn.frame.size.width - 2.0, 72.0), 114.0);
            CGFloat pillX = CGRectGetMidX(activeBtn.frame) - pillW * 0.5;
            pillX = MAX(CGRectGetMinX(capsuleFrame) + 5.0,
                        MIN(pillX, CGRectGetMaxX(capsuleFrame) - pillW - 5.0));
            CGRect targetPill = CGRectMake(pillX,
                                           CGRectGetMidY(capsuleFrame) - pillH * 0.5,
                                           pillW,
                                           pillH);

            NSNumber *prevIdx = objc_getAssociatedObject(tabBar, &kUITabLastIndexKey);
            BOOL animate = (prevIdx != nil && prevIdx.integerValue != activeIdx && !CGRectIsEmpty(pill.frame));
            objc_setAssociatedObject(tabBar, &kUITabLastIndexKey, @(activeIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

            pill.hidden = NO;
            if (animate) {
                [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.45
                                    options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                                 animations:^{
                    pill.frame = targetPill;
                    pill.layer.cornerRadius = pillH * 0.5;
                    pill.layer.cornerCurve = kCACornerCurveContinuous;
                } completion:nil];
            } else {
                pill.frame = targetPill;
                pill.layer.cornerRadius = pillH * 0.5;
                pill.layer.cornerCurve = kCACornerCurveContinuous;
            }
        } else {
            pill.hidden = YES;
        }
    } @catch (NSException *ex) {
        SLGLog(@"Exception in SLGStyleUITabBar: %@", ex.reason);
    }
}

#pragma mark - 1B. Custom NavigationUI_TabBarImpl.TabBarView (Spotify 9.1.x / iPad Sidebar)

static char kCustomTabGlassKey;

static void SLGStyleCustomTabBar(UIView *tabBar) {
    if (!tabBar || !tabBar.window) return;
    if (tabBar.bounds.size.width < 40 || tabBar.bounds.size.height < 30) return;
    if (SLGAncestorHasKey(tabBar, &kSLGTabGlassAttachedKey)) return;
    objc_setAssociatedObject(tabBar, &kSLGTabGlassAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    @try {
        SLGStripDarkBackgrounds(tabBar, YES, NO);
        BOOL isSidebar = (tabBar.bounds.size.height > tabBar.bounds.size.width * 1.45);
        CGFloat insetX = isSidebar ? 8.0 : (tabBar.bounds.size.width >= 520 ? 24.0 : 21.0);
        CGRect frame = isSidebar
            ? CGRectInset(tabBar.bounds, insetX, 12.0)
            : CGRectMake(insetX, 2.0, tabBar.bounds.size.width - insetX * 2.0, MIN(62.0, tabBar.bounds.size.height - 4.0));

        UIVisualEffectView *glass = objc_getAssociatedObject(tabBar, &kCustomTabGlassKey);
        if (!glass) {
            glass = SLGCreateGlassPane(0 /* Regular */, YES, SLGUnifiedFrostedGlassTint());
            objc_setAssociatedObject(tabBar, &kCustomTabGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (glass.superview != tabBar) [tabBar insertSubview:glass atIndex:0];
        glass.frame = frame;
        SLGApplyCornerShape(glass, isSidebar ? 26.0 : frame.size.height * 0.5, !isSidebar);
    } @catch (NSException *ex) {
        SLGLog(@"Exception in SLGStyleCustomTabBar: %@", ex.reason);
    }
}

#pragma mark - 2. Floating Unified Liquid Glass Now Playing Bar (Width-Synced + Anti-Revert)

static char kNPGlassPaneKey;
static char kNPRimKey;
static char kNPLoggedKey;

static BOOL SLGIsMiniPlayerProgressView(UIView *v, UIView *host, CGRect targetFrame) {
    if (!v || v == host || SLGIsInsideOwnView(v)) return NO;
    NSString *cls = NSStringFromClass(v.class);
    NSString *lowerCls = cls.lowercaseString;

    if ([v isKindOfClass:UIProgressView.class] ||
        [lowerCls containsString:@"slidernowplaying"] ||
        [lowerCls containsString:@"progress"] ||
        [lowerCls containsString:@"scrubber"]) {
        return YES;
    }

    BOOL isContentLeaf = ([v isKindOfClass:UILabel.class] ||
                          [v isKindOfClass:UIImageView.class] ||
                          [v isKindOfClass:UIButton.class] ||
                          [v isKindOfClass:UIControl.class]);
    CGSize s = v.bounds.size;
    if (!isContentLeaf && s.height > 0.25 && s.height <= 6.0 && s.width >= 1.0) {
        CGRect inHost = [host convertRect:v.bounds fromView:v];
        if (CGRectGetMaxY(inHost) >= CGRectGetMaxY(targetFrame) - 12.0) {
            return YES;
        }
    }
    return NO;
}

static void SLGPolishMiniPlayerSubViews(UIView *host, CGRect targetFrame) {
    SLGForEachView(host, ^(UIView *v, BOOL *stop) {
        if (v == host || SLGIsInsideOwnView(v)) return;
        CGSize s = v.bounds.size;

        // Smooth rounded artwork matching capsule corners
        if (s.width >= 34 && s.width <= 52 && fabs(s.width - s.height) < 2.0) {
            if ([v isKindOfClass:UIImageView.class] || v.layer.cornerRadius > 0 ||
                [NSStringFromClass(v.class) containsString:@"MaskView"]) {
                v.layer.cornerRadius = 12.0;
                v.layer.cornerCurve = kCACornerCurveContinuous;
                v.clipsToBounds = YES;
            }
        }

        // Hide bottom progress bar cleanly (full-screen player progress bar is untouched)
        if (SLGIsMiniPlayerProgressView(v, host, targetFrame)) {
            v.alpha = 0.0;
        }
    });
}

static BOOL SLGItemBelongsToParent(id item, UIView *parent) {
    if (item == parent) return YES;
    if ([item isKindOfClass:UILayoutGuide.class]) {
        return ((UILayoutGuide *)item).owningView == parent;
    }
    return NO;
}

// Adjust the AutoLayout leading/trailing constraints of the mini player's inner card container
// (supporting both direct UIView anchors and safeAreaLayoutGuide / layoutMarginsGuide!)
// so its artwork, song title, and buttons shift seamlessly to match the native TabBar's exact width!
static NSInteger SLGAlignMiniPlayerContentInsets(UIView *host, CGFloat leftInset, CGFloat rightInset) {
    if (!host || leftInset < 4.0 || rightInset < 4.0) return 0;
    NSInteger adjustedCount = 0;

    NSMutableArray<UIView *> *parentsToInspect = [NSMutableArray arrayWithObject:host];
    for (UIView *sub in host.subviews) {
        if (SLGIsMarkedOwnView(sub) || sub.hidden) continue;
        if (sub.bounds.size.width >= host.bounds.size.width - 36.0 && sub.bounds.size.height >= 36.0) {
            [parentsToInspect addObject:sub];
        }
    }

    for (UIView *parent in parentsToInspect) {
        for (NSLayoutConstraint *c in parent.constraints) {
            if (!c.isActive || c.relation != NSLayoutRelationEqual) continue;
            id item1 = c.firstItem;
            id item2 = c.secondItem;
            if (!item1 || !item2) continue;

            UIView *child = nil;
            BOOL childIsFirst = NO;
            if (SLGItemBelongsToParent(item1, parent) && [item2 isKindOfClass:UIView.class] && ((UIView *)item2).superview == parent) {
                child = (UIView *)item2;
                childIsFirst = NO;
            } else if (SLGItemBelongsToParent(item2, parent) && [item1 isKindOfClass:UIView.class] && ((UIView *)item1).superview == parent) {
                child = (UIView *)item1;
                childIsFirst = YES;
            } else {
                continue;
            }

            if (SLGIsInsideOwnView(child)) continue;

            static char kSLGAdjustedConstraintKey;
            BOOL alreadyManaged = [objc_getAssociatedObject(c, &kSLGAdjustedConstraintKey) boolValue];
            // Skip narrow sub-elements (artwork, buttons, title stack) — only adjust the full-card container!
            if (!alreadyManaged && child.bounds.size.width < parent.bounds.size.width * 0.50) continue;

            NSLayoutAttribute childAttr = childIsFirst ? c.firstAttribute : c.secondAttribute;
            NSLayoutAttribute parentAttr = childIsFirst ? c.secondAttribute : c.firstAttribute;

            BOOL isLeading = ((childAttr == NSLayoutAttributeLeading || childAttr == NSLayoutAttributeLeft) &&
                              (parentAttr == NSLayoutAttributeLeading || parentAttr == NSLayoutAttributeLeft ||
                               parentAttr == NSLayoutAttributeLeadingMargin || parentAttr == NSLayoutAttributeLeftMargin));
            BOOL isTrailing = ((childAttr == NSLayoutAttributeTrailing || childAttr == NSLayoutAttributeRight) &&
                               (parentAttr == NSLayoutAttributeTrailing || parentAttr == NSLayoutAttributeRight ||
                                parentAttr == NSLayoutAttributeTrailingMargin || parentAttr == NSLayoutAttributeRightMargin));

            if (!isLeading && !isTrailing) continue;

            CGFloat absConst = fabs(c.constant);

            // Outer margin between host (440pt) and card (~424pt) has constant ~8pt (or already managed across collapse/expand)
            BOOL isOuterMargin = (parent == host && absConst <= 115.0);
            if (!alreadyManaged && !isOuterMargin) continue;

            // Compute desired constant relative to guide/parent horizontal edge
            CGFloat guideLeft = 0.0;
            CGFloat guideRight = 0.0;
            id parentAnchorObj = childIsFirst ? item2 : item1;
            if ([parentAnchorObj isKindOfClass:UILayoutGuide.class]) {
                CGRect gf = ((UILayoutGuide *)parentAnchorObj).layoutFrame;
                if (gf.size.width > 100.0) {
                    guideLeft = gf.origin.x;
                    guideRight = parent.bounds.size.width - CGRectGetMaxX(gf);
                }
            }
            CGFloat effLeft = MAX(0.0, leftInset - guideLeft);
            CGFloat effRight = MAX(0.0, rightInset - guideRight);

            CGFloat desired = 0;
            if (isLeading) {
                desired = childIsFirst ? effLeft : -effLeft;
            } else {
                desired = childIsFirst ? -effRight : effRight;
            }

            objc_setAssociatedObject(c, &kSLGAdjustedConstraintKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (fabs(c.constant - desired) > 0.5) {
                c.constant = desired;
                adjustedCount++;
            } else {
                adjustedCount++;
            }
        }
    }

    // Fallback for frame-based direct card subview if no AutoLayout constraint matched
    if (adjustedCount == 0) {
        CGFloat targetW = host.bounds.size.width - leftInset - rightInset;
        for (UIView *sub in host.subviews) {
            if (SLGIsMarkedOwnView(sub) || sub.hidden) continue;
            if (sub.bounds.size.width > targetW + 1.0 && sub.bounds.size.height >= 36.0) {
                CGRect f = sub.frame;
                f.origin.x = leftInset;
                f.size.width = targetW;
                sub.frame = f;
                adjustedCount++;
            }
        }
    }

    return adjustedCount;
}

static void SLGStyleNowPlayingBar(UIView *barHost) {
    if (!barHost || !barHost.window) return;
    if (barHost.bounds.size.width < 160 || barHost.bounds.size.height < 36) return;
    if (SLGAncestorHasKey(barHost, &kSLGNPGlassAttachedKey)) return;

    @try {
        // Avoid styling full-screen container directly if its height > 120; find the mini-bar host inside
        UIView *targetHost = barHost;
        if (barHost.bounds.size.height > 120.0) {
            __block UIView *foundSub = nil;
            SLGForEachView(barHost, ^(UIView *v, BOOL *stop) {
                if (v == barHost || SLGIsInsideOwnView(v)) return;
                if (v.bounds.size.width >= 200.0 && v.bounds.size.height >= 44.0 && v.bounds.size.height <= 80.0) {
                    foundSub = v;
                    *stop = YES;
                }
            });
            if (!foundSub) return;
            targetHost = foundSub;
        }

        objc_setAssociatedObject(targetHost, &kSLGNPGlassAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        gActiveNowPlayingHost = targetHost;

        // 1. Strip solid track/dark backgrounds AND mark every card layer so swipe-to-skip can NEVER paint solid fills back
        SLGStripDarkBackgrounds(targetHost, YES, YES);

        // 2. Match horizontal geometry: full native TabBar width when expanded, or compact inline between Left/Right circles when collapsed!
        UIWindow *win = targetHost.window;
        CGRect platterWin = SLGFindTabBarPlatterRectInWindow(win);
        CGFloat hostW = targetHost.bounds.size.width;
        CGFloat hostH = MIN(targetHost.bounds.size.height, 64.0);

        CGFloat baseMinX = (hostW >= 520.0) ? 24.0 : 21.0;
        CGFloat baseWidth = hostW - baseMinX * 2.0;

        if (!CGRectIsNull(platterWin)) {
            CGRect platterInHost = [targetHost convertRect:platterWin fromView:win];
            CGFloat candidateMinX = MAX(8.0, platterInHost.origin.x);
            CGFloat candidateW = platterInHost.size.width;
            if (candidateW >= 220.0 && candidateMinX + candidateW <= hostW - 4.0) {
                baseMinX = candidateMinX;
                baseWidth = candidateW;
            }
        }

        BOOL useCollapsedInline = (gDockCollapsed && hostW < 520.0);
        CGFloat targetMinX = baseMinX;
        CGFloat targetWidth = baseWidth;

        if (useCollapsedInline) {
            CGFloat circleDia = (hostW <= 395.0) ? 52.0 : 56.0;
            CGFloat gap = (hostW <= 395.0) ? 8.0 : 10.0;
            CGFloat sideReserve = circleDia + gap;
            CGFloat inlineW = baseWidth - sideReserve * 2.0;
            if (inlineW >= 180.0) {
                targetMinX = baseMinX + sideReserve;
                targetWidth = inlineW;
            }
        }

        // Toggle secondary Connect/Devices button inside the Mini Player stack so song title has generous width in inline mode!
        SLGForEachView(targetHost, ^(UIView *v, BOOL *stop) {
            if (SLGIsInsideOwnView(v)) return;
            NSString *cls = NSStringFromClass(v.class);
            if ([cls containsString:@"ConnectButtonView"]) {
                BOOL shouldHide = useCollapsedInline;
                if (v.hidden != shouldHide) {
                    v.hidden = shouldHide;
                    v.alpha = shouldHide ? 0.0 : 1.0;
                }
            }
        });

        // Allow vertical translation down to the TabBar baseline without ancestor clipping
        UIView *anc = targetHost.superview;
        for (int up = 0; anc && up < 3; up++) {
            if (anc.bounds.size.height > 0 && anc.bounds.size.height <= 140.0 && anc.clipsToBounds) {
                anc.clipsToBounds = NO;
            }
            anc = anc.superview;
        }

        CGFloat rightInset = MAX(8.0, hostW - (targetMinX + targetWidth));
        NSInteger alignedCount = SLGAlignMiniPlayerContentInsets(targetHost, targetMinX, rightInset);

        CGRect targetFrame = CGRectMake(targetMinX, 0.0, targetWidth, hostH);
        if (targetFrame.size.width < 140 || targetFrame.size.height < 36) return;

        CGFloat radius = targetFrame.size.height * 0.5;
        SLGPolishMiniPlayerSubViews(targetHost, targetFrame);

        // 3. Mirror Apple's native TabBar platter Liquid Glass exactly (pure untinted Regular glass, same UIUserInterfaceStyle!)
        targetHost.clipsToBounds = NO;
        UIUserInterfaceStyle matchedStyle = UIUserInterfaceStyleDark;
        BOOL clonedNative = NO;
        UIVisualEffect *matchedEffect = SLGCreateTabBarMatchedGlassEffect(win, &matchedStyle, &clonedNative);

        UIVisualEffectView *glass = objc_getAssociatedObject(targetHost, &kNPGlassPaneKey);
        if (!glass) {
            glass = [[UIVisualEffectView alloc] initWithEffect:matchedEffect];
            glass.userInteractionEnabled = NO;
            glass.layer.zPosition = -1;
            SLGMarkOwnView(glass);
            objc_setAssociatedObject(targetHost, &kNPGlassPaneKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            static char kLastMatchedKey;
            NSString *mKey = [NSString stringWithFormat:@"%ld_%d", (long)matchedStyle, clonedNative];
            if (![objc_getAssociatedObject(glass, &kLastMatchedKey) isEqualToString:mKey]) {
                objc_setAssociatedObject(glass, &kLastMatchedKey, mKey, OBJC_ASSOCIATION_COPY_NONATOMIC);
                glass.effect = matchedEffect;
            }
        }
        if (glass.superview != targetHost) {
            [targetHost insertSubview:glass atIndex:0];
        } else if (targetHost.subviews.firstObject != glass) {
            [targetHost sendSubviewToBack:glass];
        }
        BOOL npOverlapsTabBar = NO;
        if (!gDockCollapsed && !CGRectIsNull(platterWin) && platterWin.size.height > 20.0) {
            CGRect hostWin = [win convertRect:targetHost.bounds fromView:targetHost];
            if (CGRectGetMaxY(hostWin) > CGRectGetMinY(platterWin) + 10.0) {
                npOverlapsTabBar = YES;
            }
        }
        // Auto-clear stale flag if no modal is currently presented
        if (gCreateMenuPresented && win.rootViewController && win.rootViewController.presentedViewController == nil && !npOverlapsTabBar) {
            gCreateMenuPresented = NO;
        }
        BOOL hideForCreateSheet = (!gDockCollapsed && (gCreateMenuPresented || npOverlapsTabBar));
        glass.hidden = hideForCreateSheet;
        glass.alpha = hideForCreateSheet ? 0.0 : 1.0;
        if (hideForCreateSheet) {
            targetHost.alpha = 0.0;
        } else if (targetHost.alpha < 0.05) {
            targetHost.alpha = 1.0;
        }
        glass.overrideUserInterfaceStyle = matchedStyle;

        if (!CGRectEqualToRect(glass.frame, targetFrame)) {
            glass.frame = targetFrame;
        }
        SLGApplyCornerShape(glass, radius, YES);

        if (!SLGSupportsLiquidGlass()) {
            UIView *rim = objc_getAssociatedObject(targetHost, &kNPRimKey);
            if (!rim) {
                rim = [[UIView alloc] initWithFrame:targetFrame];
                rim.userInteractionEnabled = NO;
                rim.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
                rim.layer.borderWidth = 0.75;
                rim.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
                rim.layer.zPosition = -0.8;
                SLGMarkOwnView(rim);
                objc_setAssociatedObject(targetHost, &kNPRimKey, rim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (rim.superview != targetHost) [targetHost insertSubview:rim aboveSubview:glass];
            rim.frame = targetFrame;
            rim.layer.cornerRadius = radius;
            rim.layer.cornerCurve = kCACornerCurveContinuous;
        }

        if (!objc_getAssociatedObject(targetHost, &kNPLoggedKey)) {
            objc_setAssociatedObject(targetHost, &kNPLoggedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            SLGLog(@"Styled NowPlayingBar v9! host=%@ bounds=(%.0fx%.0f) alignedGlass=(%.1f,%.1f %.1fx%.1f) platter=%@ style=%ld cloned=%@ alignedC=%ld",
                   NSStringFromClass(targetHost.class), hostW, hostH,
                   targetFrame.origin.x, targetFrame.origin.y, targetFrame.size.width, targetFrame.size.height,
                   CGRectIsNull(platterWin) ? @"NO" : @"YES", (long)matchedStyle, clonedNative ? @"YES" : @"NO", (long)alignedCount);
        }
    } @catch (NSException *ex) {
        SLGLog(@"Exception in SLGStyleNowPlayingBar: %@", ex.reason);
    }
}

#pragma mark - 2B. Apple Music Scroll-Collapse Floating Dock (Left Home + Inline MiniPlayer + Right Search)

@interface SLGGlassCircleButton : UIControl
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong) UIImageView *iconView;
- (instancetype)initWithSymbolName:(NSString *)symbolName;
- (void)applyCurrentTheme;
@end

@implementation SLGGlassCircleButton

- (instancetype)initWithSymbolName:(NSString *)symbolName {
    self = [super initWithFrame:CGRectMake(0, 0, 56, 56)];
    if (self) {
        self.clipsToBounds = NO;
        SLGMarkOwnView(self);

        _glassView = [[UIVisualEffectView alloc] initWithEffect:SLGCreateGlassEffect(0 /* Regular */, YES, nil)];
        _glassView.userInteractionEnabled = NO;
        SLGMarkOwnView(_glassView);
        [self addSubview:_glassView];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
        UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
        _iconView = [[UIImageView alloc] initWithImage:img];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        SLGMarkOwnView(_iconView);
        [self addSubview:_iconView];

        [self applyCurrentTheme];
    }
    return self;
}

- (void)applyCurrentTheme {
    UIUserInterfaceStyle st = SLGTargetInterfaceStyle();
    self.overrideUserInterfaceStyle = st;
    self.glassView.overrideUserInterfaceStyle = st;
    self.iconView.tintColor = gIsLightTheme ? [UIColor colorWithWhite:0.08 alpha:1.0] : UIColor.whiteColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.glassView.frame = self.bounds;
    SLGApplyCornerShape(self.glassView, self.bounds.size.height * 0.5, YES);
    self.iconView.frame = self.bounds;
    [self applyCurrentTheme];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.18 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.5
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.90, 0.90) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

static UITabBarController * _Nullable SLGFindTabBarControllerForTabBar(UITabBar *tabBar) {
    if (!tabBar) return nil;
    if ([tabBar.delegate isKindOfClass:UITabBarController.class]) {
        return (UITabBarController *)tabBar.delegate;
    }
    UIResponder *resp = tabBar.nextResponder;
    while (resp) {
        if ([resp isKindOfClass:UITabBarController.class]) {
            return (UITabBarController *)resp;
        }
        resp = resp.nextResponder;
    }
    return nil;
}

static void SLGSwitchToSpotifyTab(UITabBar *tabBar, BOOL selectSearch) {
    UITabBarController *tbc = SLGFindTabBarControllerForTabBar(tabBar);
    if (!tbc || tbc.viewControllers.count == 0) return;

    NSUInteger targetIdx = 0; // Home is index 0
    if (selectSearch) {
        targetIdx = MIN((NSUInteger)1, tbc.viewControllers.count - 1);
        NSArray<UITabBarItem *> *items = tabBar.items;
        for (NSUInteger i = 0; i < items.count && i < tbc.viewControllers.count; i++) {
            NSString *title = (items[i].title ?: @"").lowercaseString;
            if ([title containsString:@"搜索"] || [title containsString:@"search"]) {
                targetIdx = i;
                break;
            }
        }
    }

    if (tbc.selectedIndex != targetIdx) {
        tbc.selectedIndex = targetIdx;
        if (tbc.delegate && [tbc.delegate respondsToSelector:@selector(tabBarController:didSelectViewController:)]) {
            UIViewController *selVC = tbc.viewControllers[targetIdx];
            [tbc.delegate tabBarController:tbc didSelectViewController:selVC];
        }
    }
}

@interface SLGCollapsedDockOverlayView : UIView
@property (nonatomic, strong) SLGGlassCircleButton *homeButton;
@property (nonatomic, strong) SLGGlassCircleButton *searchButton;
@property (nonatomic, weak) UITabBar *ownerTabBar;
@end

@implementation SLGCollapsedDockOverlayView

- (instancetype)initWithTabBar:(UITabBar *)tabBar {
    self = [super initWithFrame:tabBar.frame];
    if (self) {
        _ownerTabBar = tabBar;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.alpha = 0.0;
        self.overrideUserInterfaceStyle = SLGTargetInterfaceStyle();
        SLGMarkOwnView(self);

        _homeButton = [[SLGGlassCircleButton alloc] initWithSymbolName:@"house.fill"];
        [_homeButton addTarget:self action:@selector(handleHomeTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_homeButton];

        _searchButton = [[SLGGlassCircleButton alloc] initWithSymbolName:@"magnifyingglass"];
        [_searchButton addTarget:self action:@selector(handleSearchTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_searchButton];
    }
    return self;
}

- (void)handleHomeTap {
    UITabBar *tb = self.ownerTabBar ?: gActiveTabBar;
    SLGSetDockCollapsed(NO, YES);
    // If user is not currently on Home tab, navigate back to Home; if already on Home, simply expand full TabBar!
    UITabBarController *tbc = SLGFindTabBarControllerForTabBar(tb);
    if (tbc && tbc.selectedIndex != 0) {
        SLGSwitchToSpotifyTab(tb, NO);
    }
}

- (void)handleSearchTap {
    UITabBar *tb = self.ownerTabBar ?: gActiveTabBar;
    SLGSetDockCollapsed(NO, YES);
    SLGSwitchToSpotifyTab(tb, YES);
}

// Precision hit-testing: Left/Right circle buttons handle their own taps,
// while the middle area forwards taps & horizontal swipes directly to the lowered inline Mini Player!
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!gDockCollapsed || self.alpha < 0.05 || self.hidden) {
        return nil;
    }

    CGPoint ptHome = [self convertPoint:point toView:self.homeButton];
    if ([self.homeButton pointInside:ptHome withEvent:event]) {
        return self.homeButton;
    }

    CGPoint ptSearch = [self convertPoint:point toView:self.searchButton];
    if ([self.searchButton pointInside:ptSearch withEvent:event]) {
        return self.searchButton;
    }

    // Forward middle zone touches to the translated Mini Player host (since its ancestor container bounds didn't move down!)
    UIView *npHost = gActiveNowPlayingHost;
    if (npHost && npHost.window == self.window && !npHost.hidden && npHost.alpha > 0.05) {
        CGPoint ptNP = [self convertPoint:point toView:npHost];
        if (CGRectContainsPoint(npHost.bounds, ptNP)) {
            UIView *hit = [npHost hitTest:ptNP withEvent:event];
            if (hit) return hit;
        }
    }

    return nil;
}

@end

static char kSLGCollapsedDockOverlayKey;

static SLGCollapsedDockOverlayView * _Nullable SLGEnsureCollapsedDockOverlay(UITabBar *tabBar) {
    if (!tabBar || !tabBar.superview) return nil;
    SLGCollapsedDockOverlayView *overlay = objc_getAssociatedObject(tabBar, &kSLGCollapsedDockOverlayKey);
    if (!overlay) {
        overlay = [[SLGCollapsedDockOverlayView alloc] initWithTabBar:tabBar];
        objc_setAssociatedObject(tabBar, &kSLGCollapsedDockOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != tabBar.superview) {
        [tabBar.superview insertSubview:overlay aboveSubview:tabBar];
    }
    overlay.overrideUserInterfaceStyle = SLGTargetInterfaceStyle();
    [overlay.homeButton applyCurrentTheme];
    [overlay.searchButton applyCurrentTheme];
    return overlay;
}

static void SLGUpdateCollapsedDockLayout(UIWindow *win) {
    UITabBar *tabBar = gActiveTabBar;
    if (!tabBar || !tabBar.superview || !win || tabBar.window != win) return;

    SLGCollapsedDockOverlayView *overlay = SLGEnsureCollapsedDockOverlay(tabBar);
    if (!overlay) return;

    CGRect platterWin = SLGFindTabBarPlatterRectInWindow(win);
    if (CGRectIsNull(platterWin) || platterWin.size.width < 200.0) return;

    // Position overlay matching tabBar's un-transformed frame in superview
    CGPoint tbCenter = tabBar.center;
    CGSize tbSize = tabBar.bounds.size;
    CGRect unTransformedTabFrame = CGRectMake(tbCenter.x - tbSize.width * 0.5, tbCenter.y - tbSize.height * 0.5, tbSize.width, tbSize.height);
    if (!CGRectEqualToRect(overlay.frame, unTransformedTabFrame)) {
        overlay.frame = unTransformedTabFrame;
    }

    CGFloat winW = win.bounds.size.width;
    CGFloat circleDia = (winW <= 395.0) ? 52.0 : 56.0;
    CGRect platterInOverlay = [overlay convertRect:platterWin fromView:win];
    CGFloat midY = CGRectGetMidY(platterInOverlay);

    CGRect homeFrame = CGRectMake(platterInOverlay.origin.x, midY - circleDia * 0.5, circleDia, circleDia);
    CGRect searchFrame = CGRectMake(CGRectGetMaxX(platterInOverlay) - circleDia, midY - circleDia * 0.5, circleDia, circleDia);

    // Update circle button centers & bounds cleanly without fighting highlight transform
    if (!CGRectEqualToRect(overlay.homeButton.bounds, CGRectMake(0, 0, circleDia, circleDia))) {
        overlay.homeButton.bounds = CGRectMake(0, 0, circleDia, circleDia);
    }
    overlay.homeButton.center = CGPointMake(CGRectGetMidX(homeFrame), CGRectGetMidY(homeFrame));

    if (!CGRectEqualToRect(overlay.searchButton.bounds, CGRectMake(0, 0, circleDia, circleDia))) {
        overlay.searchButton.bounds = CGRectMake(0, 0, circleDia, circleDia);
    }
    overlay.searchButton.center = CGPointMake(CGRectGetMidX(searchFrame), CGRectGetMidY(searchFrame));
}

static void SLGSetDockCollapsed(BOOL collapsed, BOOL animated) {
    UITabBar *tabBar = gActiveTabBar;
    if (!tabBar || !tabBar.window) {
        gDockCollapsed = NO;
        return;
    }
    UIWindow *win = tabBar.window;
    // Only collapse on compact phone / narrow split-view widths (keep wide iPad bar expanded)
    if (collapsed && win.bounds.size.width >= 520.0) {
        collapsed = NO;
    }
    if (gDockCollapsed == collapsed) return;

    // Capture fresh expanded platter geometry BEFORE collapsing!
    if (collapsed) {
        SLGFindTabBarPlatterRectInWindow(win);
        if (gCachedPlatterWinRect.size.width < 200.0) return;
    }

    gDockCollapsed = collapsed;
    gLastDockToggleTime = CACurrentMediaTime();

    SLGCollapsedDockOverlayView *overlay = SLGEnsureCollapsedDockOverlay(tabBar);
    SLGUpdateCollapsedDockLayout(win);

    UIView *npHost = gActiveNowPlayingHost;
    CGAffineTransform targetNPTransform = CGAffineTransformIdentity;

    if (collapsed && npHost && npHost.window == win) {
        // Compute exact vertical offset to center Mini Player directly between Left Home & Right Search circles
        CGAffineTransform oldT = npHost.transform;
        CGPoint curMidWin = [win convertPoint:CGPointMake(CGRectGetMidX(npHost.bounds), CGRectGetMidY(npHost.bounds)) fromView:npHost];
        CGFloat baseMidY = curMidWin.y - oldT.ty;
        CGFloat deltaY = CGRectGetMidY(gCachedPlatterWinRect) - baseMidY;
        if (deltaY > 10.0 && deltaY < 160.0) {
            targetNPTransform = CGAffineTransformMakeTranslation(0.0, deltaY);
        }
    }

    if (collapsed) {
        // Prepare circle buttons starting slightly scaled down before springing in
        overlay.hidden = NO;
        if (overlay.alpha < 0.05) {
            overlay.homeButton.transform = CGAffineTransformMakeScale(0.68, 0.68);
            overlay.searchButton.transform = CGAffineTransformMakeScale(0.68, 0.68);
        }
    }

    void (^applyState)(void) = ^{
        if (collapsed) {
            tabBar.alpha = 0.0;
            tabBar.transform = CGAffineTransformMakeScale(0.90, 0.84);
            tabBar.userInteractionEnabled = NO;

            overlay.alpha = 1.0;
            overlay.homeButton.transform = CGAffineTransformIdentity;
            overlay.searchButton.transform = CGAffineTransformIdentity;
        } else {
            tabBar.alpha = 1.0;
            tabBar.transform = CGAffineTransformIdentity;
            tabBar.userInteractionEnabled = YES;

            overlay.alpha = 0.0;
            overlay.homeButton.transform = CGAffineTransformMakeScale(0.68, 0.68);
            overlay.searchButton.transform = CGAffineTransformMakeScale(0.68, 0.68);
        }

        if (npHost && npHost.window == win) {
            SLGStyleNowPlayingBar(npHost);
            npHost.transform = targetNPTransform;
            [npHost layoutIfNeeded];
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.44
                              delay:0.0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:applyState
                         completion:^(BOOL finished) {
            if (!gDockCollapsed && overlay) {
                overlay.hidden = YES;
            }
        }];
    } else {
        applyState();
        if (!gDockCollapsed && overlay) {
            overlay.hidden = YES;
        }
    }
}

static void SLGInstallScrollCollapseHook(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL sel = @selector(setContentOffset:);
        Method m = class_getInstanceMethod(UIScrollView.class, sel);
        if (!m) return;

        const char *types = method_getTypeEncoding(m);
        __block IMP origIMP = method_getImplementation(m);

        static char kSLGLastOffsetYKey;
        static char kSLGAccumDeltaYKey;

        IMP newIMP = imp_implementationWithBlock(^(UIScrollView *sv, CGPoint offset) {
            if (origIMP) {
                ((void (*)(id, SEL, CGPoint))origIMP)(sv, sel, offset);
            }
            // Fast exits: only react to real user finger drags/flings on main vertical content lists on compact screens
            if (!sv.isDragging && !sv.isTracking && !sv.isDecelerating) return;
            UIWindow *win = sv.window;
            if (!win || win.bounds.size.width >= 520.0) return;
            if (sv.bounds.size.height < win.bounds.size.height * 0.45) return;
            if (sv.contentSize.height <= sv.bounds.size.height + 120.0) return;
            if ([sv isKindOfClass:UITextView.class]) return;
            if (win.rootViewController.presentedViewController != nil) return;

            NSNumber *prevNum = objc_getAssociatedObject(sv, &kSLGLastOffsetYKey);
            CGFloat y = offset.y;
            objc_setAssociatedObject(sv, &kSLGLastOffsetYKey, @(y), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!prevNum) return;

            CGFloat dy = y - prevNum.doubleValue;
            if (fabs(dy) < 0.2 || fabs(dy) > 120.0) return;

            // Always expand gracefully near the very top of a list
            CGFloat topInset = sv.adjustedContentInset.top;
            CGFloat relY = y + topInset;
            if (relY <= 12.0) {
                objc_setAssociatedObject(sv, &kSLGAccumDeltaYKey, @(0.0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (gDockCollapsed) {
                    SLGSetDockCollapsed(NO, YES);
                }
                return;
            }

            // Ignore rubber-band bounce at the very bottom
            CGFloat maxY = sv.contentSize.height - sv.bounds.size.height + sv.adjustedContentInset.bottom;
            if (y > maxY - 8.0) return;

            CGFloat accum = [objc_getAssociatedObject(sv, &kSLGAccumDeltaYKey) doubleValue];
            if ((dy > 0 && accum < 0) || (dy < 0 && accum > 0)) {
                accum = 0.0; // Direction reversed — reset accumulator
            }
            accum += dy;
            objc_setAssociatedObject(sv, &kSLGAccumDeltaYKey, @(accum), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

            CFTimeInterval now = CACurrentMediaTime();
            if (now - gLastDockToggleTime < 0.22) return; // Debounce rapid flick jitter

            if (!gDockCollapsed && accum >= 38.0 && relY > 28.0) {
                objc_setAssociatedObject(sv, &kSLGAccumDeltaYKey, @(0.0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                SLGSetDockCollapsed(YES, YES);
            } else if (gDockCollapsed && accum <= -28.0) {
                objc_setAssociatedObject(sv, &kSLGAccumDeltaYKey, @(0.0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                SLGSetDockCollapsed(NO, YES);
            }
        });

        if (!class_addMethod(UIScrollView.class, sel, newIMP, types)) {
            origIMP = method_setImplementation(m, newIMP);
        }
    });
}

#pragma mark - 3. Bottom Sheets & "Create" Menu Liquid Glass Styling

static BOOL SLGShouldSkipSheetClassName(NSString *name) {
    if (!name || name.length == 0) return YES;
    NSString *lower = name.lowercaseString;
    if ([lower containsString:@"nowplaying"] ||
        [lower containsString:@"musicapppagehosting"] ||
        [lower containsString:@"pagehosting"] ||
        [lower containsString:@"navigationcontroller"] ||
        [lower containsString:@"tabbarcontroller"] ||
        [lower containsString:@"lyrics"] ||
        [lower containsString:@"canvas"] ||
        [lower containsString:@"fullscreen"] ||
        [lower containsString:@"imagepicker"] ||
        [lower containsString:@"camera"] ||
        [lower containsString:@"safari"] ||
        [lower containsString:@"authentication"] ||
        [lower containsString:@"activityview"] ||
        [lower containsString:@"uialertcontroller"] ||
        [lower containsString:@"search"] ||
        [lower containsString:@"webview"] ||
        [lower containsString:@"login"] ||
        [lower containsString:@"sidedrawer"]) {
        return YES;
    }
    return NO;
}

static void SLGClearSheetAncestorsAndCardBackgrounds(UIView *rootToClear, UIView *cardView) {
    // Strip opaque backgrounds from outer wrapper ancestors between vc.view and cardView (no extra glass on outer wrappers!)
    if (rootToClear && cardView) {
        UIView *cur = cardView.superview;
        while (cur && cur != rootToClear) {
            if (!SLGIsInsideOwnView(cur)) {
                cur.backgroundColor = UIColor.clearColor;
                cur.layer.backgroundColor = NULL;
                cur.layer.shadowOpacity = 0.0f;
                SLGProtectClearBackground(cur);
            }
            cur = cur.superview;
        }
    }
    if (!cardView) return;
    CGSize s = cardView.bounds.size;

    SLGForEachView(cardView, ^(UIView *v, BOOL *stop) {
        if (SLGIsInsideOwnView(v)) return;
        if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
        if (SLGIsSpotifyGreen(v.backgroundColor)) return;

        CGSize vs = v.bounds.size;
        // Preserve small circular icon badge circles inside "Create" menu rows, softening them into crisp translucent badges
        BOOL isSmallRoundBadge = (vs.width >= 28.0 && vs.width <= 64.0 &&
                                  fabs(vs.width - vs.height) <= 4.0 &&
                                  v.layer.cornerRadius >= vs.height * 0.35);
        if (isSmallRoundBadge) {
            UIColor *badgeColor = gIsLightTheme ? [UIColor colorWithWhite:0.0 alpha:0.07] : [UIColor colorWithWhite:1.0 alpha:0.12];
            if (SLGIsDarkNeutralSurfaceColor(v.backgroundColor) || objc_getAssociatedObject(v, &kSLGOrigBgColorKey) != nil) {
                BOOL prev = gSLGThemeApplying;
                gSLGThemeApplying = YES;
                v.backgroundColor = badgeColor;
                gSLGThemeApplying = prev;
            }
            return;
        }

        // Preserve small pill grab handle at top of sheet
        BOOL isGrabber = (vs.height >= 2.5 && vs.height <= 7.0 && vs.width >= 24.0 && vs.width <= 72.0);
        if (isGrabber) {
            BOOL prev = gSLGThemeApplying;
            gSLGThemeApplying = YES;
            v.backgroundColor = gIsLightTheme ? [UIColor colorWithWhite:0.0 alpha:0.22] : [UIColor colorWithWhite:1.0 alpha:0.32];
            gSLGThemeApplying = prev;
            return;
        }

        BOOL isWideOrTable = (v == cardView ||
                              [v isKindOfClass:UIScrollView.class] ||
                              [v isKindOfClass:UITableView.class] ||
                              [v isKindOfClass:UICollectionView.class] ||
                              [v isKindOfClass:UITableViewCell.class] ||
                              [v isKindOfClass:UICollectionViewCell.class] ||
                              vs.width >= s.width * 0.65);

        if (isWideOrTable && (SLGIsDarkNeutralSurfaceColor(v.backgroundColor) || v == cardView)) {
            v.backgroundColor = UIColor.clearColor;
            SLGProtectClearBackground(v);
        }
        if (isWideOrTable && v.layer.backgroundColor) {
            UIColor *lc = [UIColor colorWithCGColor:v.layer.backgroundColor];
            if (SLGIsDarkNeutralSurfaceColor(lc)) {
                v.layer.backgroundColor = NULL;
                SLGProtectClearBackground(v);
            }
        }
        if ([v isKindOfClass:UITableViewCell.class]) {
            UITableViewCell *cell = (UITableViewCell *)v;
            if (cell.contentView) cell.contentView.backgroundColor = UIColor.clearColor;
            if (cell.backgroundView) cell.backgroundView.alpha = 0.0;
        } else if ([v isKindOfClass:UICollectionViewCell.class]) {
            UICollectionViewCell *cell = (UICollectionViewCell *)v;
            if (cell.contentView) cell.contentView.backgroundColor = UIColor.clearColor;
            if (cell.backgroundView) cell.backgroundView.alpha = 0.0;
        }
    });
}

static void SLGApplySingleLiquidGlassToSheetCard(UIView *cardView, UIView * _Nullable vcRootView, CGFloat cornerRadius) {
    if (!cardView || !cardView.window || SLGIsInsideOwnView(cardView)) return;
    CGSize s = cardView.bounds.size;
    if (s.width < 180.0 || s.height < 110.0) return;

    @try {
        SLGClearSheetAncestorsAndCardBackgrounds(vcRootView, cardView);

        UIWindow *win = cardView.window;
        UIUserInterfaceStyle matchedStyle = UIUserInterfaceStyleDark;
        UIVisualEffect *matchedEffect = SLGCreateTabBarMatchedGlassEffect(win, &matchedStyle, NULL);

        // If cardView is a UIScrollView (like CreateMenuScrollView), mount glass behind it in cardView.superview
        // so the glass card stays rock-solid when scrolling and never creates nested double containers!
        BOOL mountInSuperview = ([cardView isKindOfClass:UIScrollView.class] && cardView.superview != nil);
        UIView *host = mountInSuperview ? cardView.superview : cardView;
        host.clipsToBounds = NO;

        UIVisualEffectView *glass = objc_getAssociatedObject(cardView, &kSLGSheetGlassKey);
        if (!glass) {
            glass = [[UIVisualEffectView alloc] initWithEffect:matchedEffect];
            glass.userInteractionEnabled = NO;
            glass.layer.zPosition = -1;
            SLGMarkOwnView(glass);
            objc_setAssociatedObject(cardView, &kSLGSheetGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (mountInSuperview) {
            if (glass.superview != host) {
                [host insertSubview:glass belowSubview:cardView];
            }
        } else {
            if (glass.superview != host) {
                [host insertSubview:glass atIndex:0];
            } else if (host.subviews.firstObject != glass) {
                [host sendSubviewToBack:glass];
            }
        }
        glass.hidden = NO;
        glass.alpha = 1.0;
        glass.overrideUserInterfaceStyle = matchedStyle;

        CGRect glassFrame;
        if (mountInSuperview) {
            glassFrame = cardView.frame;
        } else {
            CGRect cardWin = [win convertRect:cardView.bounds fromView:cardView];
            BOOL touchesEdges = (cardWin.size.width >= win.bounds.size.width - 4.0);
            CGFloat sidePad = touchesEdges ? 12.0 : 0.0;
            CGFloat bottomPad = (CGRectGetMaxY(cardWin) >= win.bounds.size.height - 4.0) ? MAX(8.0, cardView.safeAreaInsets.bottom * 0.25) : 0.0;
            glassFrame = CGRectMake(sidePad, 0.0, s.width - sidePad * 2.0, s.height - bottomPad);
        }

        if (!CGRectEqualToRect(glass.frame, glassFrame)) {
            glass.frame = glassFrame;
        }
        SLGApplyCornerShape(glass, cornerRadius, NO);

        if (!objc_getAssociatedObject(cardView, &kSLGSheetStyledKey)) {
            objc_setAssociatedObject(cardView, &kSLGSheetStyledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CGRect cardWin = [win convertRect:cardView.bounds fromView:cardView];
            SLGLog(@"Styled Single Sheet Liquid Glass! card=%@ host=%@ winFrame=(%.0f,%.0f %.0fx%.0f)",
                   NSStringFromClass(cardView.class), NSStringFromClass(host.class),
                   cardWin.origin.x, cardWin.origin.y, cardWin.size.width, cardWin.size.height);
        }
    } @catch (NSException *ex) {
        SLGLog(@"Exception in SLGApplySingleLiquidGlassToSheetCard: %@", ex.reason);
    }
}

static void SLGClearSheetDetentGlassBackground(UIViewController *vc) {
    if (!vc) return;
    id pres = vc.presentationController;
    if (!pres && [vc respondsToSelector:@selector(sheetPresentationController)]) {
        pres = vc.sheetPresentationController;
    }
    if (!pres) return;

    Class colorEffCls = NSClassFromString(@"UIColorEffect");
    SEL effWithColorSel = NSSelectorFromString(@"effectWithColor:");
    SEL setBgEffSel = NSSelectorFromString(@"setBackgroundEffect:");
    UIVisualEffect *clearEffect = nil;
    if (colorEffCls && [colorEffCls respondsToSelector:effWithColorSel]) {
        clearEffect = ((id (*)(id, SEL, UIColor *))objc_msgSend)(colorEffCls, effWithColorSel, UIColor.clearColor);
    }

    if (clearEffect && [pres respondsToSelector:@selector(detents)]) {
        NSArray *detents = ((id (*)(id, SEL))objc_msgSend)(pres, @selector(detents));
        BOOL modified = NO;
        for (id detent in detents) {
            if ([detent respondsToSelector:setBgEffSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(detent, setBgEffSel, clearEffect);
                modified = YES;
            }
        }
        if (modified && [pres respondsToSelector:@selector(setDetents:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(pres, @selector(setDetents:), detents);
        }
    }
    if ([pres respondsToSelector:@selector(setPrefersGrabberVisible:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(pres, @selector(setPrefersGrabberVisible:), NO);
    }
}

static void SLGSetMiniPlayerHiddenForCreateMenu(BOOL hidden) {
    gCreateMenuPresented = hidden;
    UIView *npHost = gActiveNowPlayingHost;
    if (!npHost || !npHost.window) return;
    UIVisualEffectView *npGlass = objc_getAssociatedObject(npHost, &kNPGlassPaneKey);
    if (hidden) {
        if (npGlass) {
            npGlass.hidden = YES;
            npGlass.alpha = 0.0;
        }
        npHost.alpha = 0.0;
    } else {
        [UIView animateWithDuration:0.20 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
            if (npGlass) {
                npGlass.hidden = NO;
                npGlass.alpha = 1.0;
            }
            npHost.alpha = 1.0;
        } completion:nil];
    }
}

static void SLGStripDropShadowBackdropForCreateMenu(UIViewController *vc, UIView *createScrollCard, UIWindow *win) {
    if (!vc || !win) return;
    CGFloat winH = win.bounds.size.height;
    CGFloat winW = win.bounds.size.width;

    // Hide the lowered Mini Player & its glass pane while CreateMenu is up so it NEVER drapes a blurry veil over the TabBar!
    if (createScrollCard && createScrollCard.bounds.size.height >= 80.0) {
        SLGSetMiniPlayerHiddenForCreateMenu(YES);
    }

    // 1. Official iOS 26.1+ API: override detent.backgroundEffect with [UIColorEffect effectWithColor:UIColor.clearColor]
    SLGClearSheetDetentGlassBackground(vc);
    if (vc.parentViewController) {
        SLGClearSheetDetentGlassBackground(vc.parentViewController);
    }

    // 2. Find the UITransitionView / UIDropShadowView wrapping this sheet
    UIView *containerView = vc.presentationController.containerView;
    if (!containerView && vc.parentViewController) {
        containerView = vc.parentViewController.presentationController.containerView;
    }
    if (!containerView) {
        for (UIView *cur = vc.view.superview; cur && cur != win; cur = cur.superview) {
            NSString *cName = NSStringFromClass(cur.class);
            if ([cName containsString:@"TransitionView"] || [cName containsString:@"DropShadowView"]) {
                containerView = cur;
                if ([cName containsString:@"TransitionView"]) break;
            }
        }
    }
    if (!containerView) return;

    // 3. Strip every system/Spotify rectangular backdrop view & glass layer inside UIDropShadowView while keeping CreateMenuScrollView intact
    SLGForEachView(containerView, ^(UIView *cv, BOOL *stopC) {
        if (cv == containerView || SLGIsInsideOwnView(cv)) return;
        if (createScrollCard && (cv == createScrollCard || [cv isDescendantOfView:createScrollCard])) return;

        CGRect cr = [win convertRect:cv.bounds fromView:cv];
        NSString *cCls = NSStringFromClass(cv.class);
        BOOL isFullscreenDimmer = ([cCls containsString:@"Dimming"] || (cr.size.height >= winH * 0.88 && cr.size.width >= winW * 0.90));
        if (isFullscreenDimmer) return;

        BOOL wrapsScrollCard = (createScrollCard && [createScrollCard isDescendantOfView:cv]);
        if (wrapsScrollCard) {
            cv.backgroundColor = UIColor.clearColor;
            cv.layer.backgroundColor = NULL;
            cv.layer.shadowOpacity = 0.0f;
            cv.layer.borderWidth = 0.0f;
            SLGProtectClearBackground(cv);
            if ([cv isKindOfClass:UIVisualEffectView.class]) {
                ((UIVisualEffectView *)cv).effect = nil;
            }
            // Strip pure decorative non-view sublayers (e.g. iOS 27 glass backdrop CALayer) on UIDropShadowView / _UIDropShadowClippingView
            if ([cCls containsString:@"DropShadow"]) {
                cv.clipsToBounds = NO;
                for (CALayer *l in cv.layer.sublayers) {
                    if (!l.delegate || ![l.delegate isKindOfClass:UIView.class]) {
                        l.opacity = 0.0f;
                    }
                }
            }
        } else {
            // Non-ancestor sibling inside UIDropShadowView / CreateMenuView (e.g. _UIRoundedRectShadowView, _UISheetBackgroundView, UIVisualEffectView)
            BOOL isDecorative = ([cv isKindOfClass:UIVisualEffectView.class] ||
                                 [cCls containsString:@"Shadow"] ||
                                 [cCls containsString:@"Backdrop"] ||
                                 [cCls containsString:@"Background"] ||
                                 [cCls containsString:@"Blur"] ||
                                 [cCls containsString:@"Glass"] ||
                                 [cCls containsString:@"Material"] ||
                                 [cCls containsString:@"Platter"] ||
                                 [cCls containsString:@"Grabber"] ||
                                 [cCls containsString:@"Sheet"] ||
                                 (cr.size.width >= winW * 0.65 && cr.size.height >= 100.0 && cr.size.height < winH * 0.85));
            if (isDecorative && ![cv isKindOfClass:UIButton.class] && ![cv isKindOfClass:UILabel.class]) {
                if ([cv isKindOfClass:UIVisualEffectView.class]) {
                    ((UIVisualEffectView *)cv).effect = nil;
                }
                cv.backgroundColor = UIColor.clearColor;
                cv.layer.backgroundColor = NULL;
                cv.layer.shadowOpacity = 0.0f;
                cv.alpha = 0.0;
                SLGProtectClearBackground(cv);
            }
        }
    });
}

static BOOL SLGVCContainsCreateMenu(UIViewController *vc) {
    if (!vc) return NO;
    if ([NSStringFromClass(vc.class) containsString:@"CreateMenu"]) return YES;
    for (UIViewController *child in vc.childViewControllers) {
        if (SLGVCContainsCreateMenu(child)) return YES;
    }
    return NO;
}

static BOOL SLGViewTreeHasSwiftUIHosting(UIView *root) {
    if (!root) return NO;
    __block BOOL found = NO;
    SLGForEachView(root, ^(UIView *v, BOOL *stop) {
        const char *cn = class_getName(v.class);
        if (cn && (strstr(cn, "_UIHostingView") != NULL || strstr(cn, "DevicePickerElement") != NULL)) {
            found = YES;
            *stop = YES;
        }
    });
    return found;
}

static void SLGInspectAndStylePresentedSheetVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded || !vc.view.window) return;
    NSString *vcName = NSStringFromClass(vc.class);
    if (SLGShouldSkipSheetClassName(vcName)) return;

    UIWindow *win = vc.view.window;
    CGFloat winH = win.bounds.size.height;
    CGFloat winW = win.bounds.size.width;
    if (winH < 300 || winW < 280) return;

    // 1. Special fast-path ONLY for Spotify's "Create" menu:
    //    Strip iOS 27's tall UIDropShadowView rectangle and mount ONE crisp floating glass card strictly behind CreateMenuScrollView!
    __block UIView *createScrollCard = nil;
    __block UIView *createOuterView = nil;
    __block BOOL isCreateMenuHierarchy = [vcName containsString:@"CreateMenu"];
    SLGForEachView(vc.view, ^(UIView *v, BOOL *stop) {
        if (SLGIsInsideOwnView(v)) return;
        NSString *cls = NSStringFromClass(v.class);
        if ([cls containsString:@"CreateMenuScrollView"]) {
            createScrollCard = v;
            isCreateMenuHierarchy = YES;
        } else if ([cls containsString:@"CreateMenuView"]) {
            createOuterView = v;
            isCreateMenuHierarchy = YES;
        }
    });
    if (isCreateMenuHierarchy) {
        SLGStripDropShadowBackdropForCreateMenu(vc, createScrollCard, win);

        if (createOuterView) {
            createOuterView.backgroundColor = UIColor.clearColor;
            createOuterView.layer.backgroundColor = NULL;
            createOuterView.layer.shadowOpacity = 0.0f;
            SLGProtectClearBackground(createOuterView);
        }

        if (createScrollCard && createScrollCard.bounds.size.height >= 80.0) {
            createScrollCard.layer.cornerRadius = 26.0;
            createScrollCard.layer.cornerCurve = kCACornerCurveContinuous;
            objc_setAssociatedObject(vc, &kSLGVCSheetTargetKey, createScrollCard, OBJC_ASSOCIATION_ASSIGN);
            SLGApplySingleLiquidGlassToSheetCard(createScrollCard, vc.presentationController.containerView ?: vc.view, 26.0);
        }
        return;
    }

    // 2. For ALL other Spotify UISheetPresentationController sheets (such as the Connect / Speaker Device Picker!):
    //    NEVER stack a 2nd or 3rd custom UIGlassEffect on top of Apple's native iOS 27 Sheet!
    //    AND if the sheet renders SwiftUI dark-hardcoded content (like DevicePickerElement), lock its appearance to clean Dark
    //    so there is ZERO double-border stacking and ZERO white-on-white unreadable SwiftUI text!
    if (SLGViewTreeHasSwiftUIHosting(vc.view)) {
        vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        vc.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        if (vc.presentationController.containerView) {
            vc.presentationController.containerView.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
        // Restore any outer dark backgrounds inside this SwiftUI sheet that may have been mapped light before hosting mounted
        BOOL prev = gSLGThemeApplying;
        gSLGThemeApplying = YES;
        SLGForEachView(vc.view, ^(UIView *sv, BOOL *stopS) {
            if (SLGIsInsideOwnView(sv)) return;
            UIColor *origBg = objc_getAssociatedObject(sv, &kSLGOrigBgColorKey);
            if (origBg) {
                sv.backgroundColor = origBg;
                objc_setAssociatedObject(sv, &kSLGOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
        gSLGThemeApplying = prev;
        return;
    }
}

#pragma mark - 4. Top Header / Filter Pills Crystal Glass Styling

static char kChipGlassPaneKey;
static char kChipRimKey;

static void SLGApplyChipGlass(UIView *chip) {
    if (!chip || !chip.window || SLGIsInsideOwnView(chip)) return;
    CGSize s = chip.bounds.size;
    if (s.width < 28 || s.height < 24 || s.height > 54) return;

    if (SLGViewHasSpotifyGreenFill(chip)) {
        UIVisualEffectView *oldGlass = objc_getAssociatedObject(chip, &kChipGlassPaneKey);
        if (oldGlass) oldGlass.hidden = YES;
        UIView *oldRim = objc_getAssociatedObject(chip, &kChipRimKey);
        if (oldRim) oldRim.hidden = YES;
        return;
    }

    UIVisualEffectView *glass = objc_getAssociatedObject(chip, &kChipGlassPaneKey);
    if (!glass) {
        glass = SLGCreateGlassPane(0 /* Regular */, YES, SLGUnifiedFrostedGlassTint());
        objc_setAssociatedObject(chip, &kChipGlassPaneKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass.hidden = NO;
    if (glass.superview != chip) {
        [chip insertSubview:glass atIndex:0];
    }
    chip.backgroundColor = UIColor.clearColor;
    chip.layer.backgroundColor = NULL;

    glass.overrideUserInterfaceStyle = SLGTargetInterfaceStyle();
    glass.frame = chip.bounds;
    SLGApplyCornerShape(glass, s.height * 0.5, YES);

    if (!SLGSupportsLiquidGlass()) {
        UIView *rim = objc_getAssociatedObject(chip, &kChipRimKey);
        if (!rim) {
            rim = [[UIView alloc] initWithFrame:chip.bounds];
            rim.userInteractionEnabled = NO;
            rim.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
            rim.layer.borderWidth = 0.6;
            rim.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
            rim.layer.zPosition = -0.8;
            SLGMarkOwnView(rim);
            objc_setAssociatedObject(chip, &kChipRimKey, rim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        rim.hidden = NO;
        if (rim.superview != chip) [chip insertSubview:rim aboveSubview:glass];
        rim.frame = chip.bounds;
        rim.layer.cornerRadius = s.height * 0.5;
        rim.layer.cornerCurve = kCACornerCurveContinuous;
    }
}

static void SLGStyleHeaderOrBar(UIView *headerView) {
    if (!headerView || !headerView.window) return;
    @try {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (SLGIsColorVisible(headerView.backgroundColor, &r, &g, &b, &a) && r < 0.14 && g < 0.14 && b < 0.14) {
            headerView.backgroundColor = UIColor.clearColor;
        }
        SLGForEachView(headerView, ^(UIView *v, BOOL *stop) {
            if (SLGIsInsideOwnView(v)) return;
            CGSize s = v.bounds.size;
            if (s.height >= 26 && s.height <= 44 && s.width >= 36 && v.layer.cornerRadius >= s.height * 0.30) {
                if (SLGViewHasSpotifyGreenFill(v)) {
                    UIVisualEffectView *oldGlass = objc_getAssociatedObject(v, &kChipGlassPaneKey);
                    if (oldGlass) oldGlass.hidden = YES;
                    return;
                }
                CGFloat cr = 0, cg = 0, cb = 0, ca = 0;
                UIColor *bg = v.backgroundColor ?: (v.layer.backgroundColor ? [UIColor colorWithCGColor:v.layer.backgroundColor] : nil);
                BOOL hasExistingChipGlass = (objc_getAssociatedObject(v, &kChipGlassPaneKey) != nil);
                BOOL isNeutralChipBg = (SLGIsColorVisible(bg, &cr, &cg, &cb, &ca) && ca > 0.18 &&
                                        ((cr < 0.35 && cg < 0.35 && cb < 0.35) ||
                                         (gIsLightTheme && cr > 0.72 && fabs(cr - cg) < 0.06 && fabs(cg - cb) < 0.06)));
                if (hasExistingChipGlass || isNeutralChipBg) {
                    SLGApplyChipGlass(v);
                }
            }
        });
    } @catch (NSException *ex) {
        SLGLog(@"Exception in SLGStyleHeaderOrBar: %@", ex.reason);
    }
}

#pragma mark - 5. Safe Pure-ObjC Runtime Swizzling & Anti-Revert Hooks

static NSMutableSet<NSString *> *SLGSwizzledKeys(void) {
    static NSMutableSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static void SLGSwizzleVoidNoArg(Class cls, SEL selector, void (^afterBlock)(id selfObj)) {
    if (!cls || !selector || !afterBlock) return;
    NSString *key = [NSString stringWithFormat:@"%@::%@", NSStringFromClass(cls), NSStringFromSelector(selector)];
    NSMutableSet *set = SLGSwizzledKeys();
    if ([set containsObject:key]) return;
    [set addObject:key];

    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;

    const char *types = method_getTypeEncoding(method);
    IMP origIMP = method_getImplementation(method);

    __block IMP savedOrigIMP = origIMP;
    IMP newIMP = imp_implementationWithBlock(^(id selfObj) {
        if (savedOrigIMP) {
            ((void (*)(id, SEL))savedOrigIMP)(selfObj, selector);
        }
        afterBlock(selfObj);
    });

    if (!class_addMethod(cls, selector, newIMP, types)) {
        savedOrigIMP = method_setImplementation(method, newIMP);
    }
}

static void SLGSwizzleVoidOneObjArg(Class cls, SEL selector, void (^afterBlock)(id selfObj, id arg)) {
    if (!cls || !selector || !afterBlock) return;
    NSString *key = [NSString stringWithFormat:@"%@::%@", NSStringFromClass(cls), NSStringFromSelector(selector)];
    NSMutableSet *set = SLGSwizzledKeys();
    if ([set containsObject:key]) return;
    [set addObject:key];

    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;

    const char *types = method_getTypeEncoding(method);
    IMP origIMP = method_getImplementation(method);

    __block IMP savedOrigIMP = origIMP;
    IMP newIMP = imp_implementationWithBlock(^(id selfObj, id arg) {
        if (savedOrigIMP) {
            ((void (*)(id, SEL, id))savedOrigIMP)(selfObj, selector, arg);
        }
        afterBlock(selfObj, arg);
    });

    if (!class_addMethod(cls, selector, newIMP, types)) {
        savedOrigIMP = method_setImplementation(method, newIMP);
    }
}

#pragma mark - 6. System Adaptive Light / Dark Theme Engine

static BOOL SLGIsProtectedDarkClassNameCStr(const char *raw) {
    if (!raw) return NO;
    // Keep full-screen player, lyrics, canvas, video feeds & SwiftUI dark-hardcoded sheets (like Connect Device Picker) in crisp dark mode!
    if (strstr(raw, "NowPlayingBar") != NULL || strstr(raw, "NowPlaying_BarImpl") != NULL ||
        strstr(raw, "MiniPlayer") != NULL) {
        return NO;
    }
    return (strstr(raw, "NowPlaying") != NULL ||
            strstr(raw, "NPV") != NULL ||
            strstr(raw, "Lyrics") != NULL ||
            strstr(raw, "Canvas") != NULL ||
            strstr(raw, "Fullscreen") != NULL ||
            strstr(raw, "WatchFeed") != NULL ||
            strstr(raw, "Clips") != NULL ||
            strstr(raw, "Story") != NULL ||
            strstr(raw, "VideoPlayer") != NULL ||
            strstr(raw, "PlaybackControls") != NULL ||
            strstr(raw, "PlaybackBar") != NULL ||
            strstr(raw, "PlayerViewController") != NULL ||
            strstr(raw, "_UIHostingView") != NULL ||
            strstr(raw, "DevicePicker") != NULL);
}

static BOOL SLGIsProtectedDarkVC(UIViewController *vc) {
    UIViewController *cur = vc;
    int guard = 0;
    while (cur && guard++ < 16) {
        if (SLGIsProtectedDarkClassNameCStr(class_getName(cur.class))) return YES;
        cur = cur.parentViewController;
    }
    return NO;
}

static BOOL SLGIsInProtectedDarkContext(UIView *v) {
    if (!v) return NO;
    UIView *cur = v;
    int depth = 0;
    while (cur && depth++ < 42) {
        const char *cn = class_getName(cur.class);
        if (cn) {
            if (strstr(cn, "NowPlayingBar") != NULL || strstr(cn, "NowPlaying_BarImpl") != NULL) {
                return NO; // Mini player explicitly adapts!
            }
            if (SLGIsProtectedDarkClassNameCStr(cn)) return YES;
        }
        if ([cur.nextResponder isKindOfClass:UIViewController.class]) {
            if (SLGIsProtectedDarkVC((UIViewController *)cur.nextResponder)) return YES;
        }
        cur = cur.superview;
    }
    return NO;
}

static BOOL SLGIsHighSaturationColor(UIColor * _Nullable color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(color, &r, &g, &b, &a)) return NO;
    if (a < 0.35) return NO;
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    return (maxC - minC) > 0.14;
}

static BOOL SLGViewHasHighSatBg(UIView *u) {
    if (!u || u.hidden || u.alpha < 0.2) return NO;
    UIColor *origBg = objc_getAssociatedObject(u, &kSLGOrigBgColorKey) ?: u.backgroundColor;
    if (SLGIsHighSaturationColor(origBg)) return YES;
    if (u.layer.backgroundColor) {
        UIColor *lbg = [UIColor colorWithCGColor:u.layer.backgroundColor];
        if (SLGIsHighSaturationColor(lbg)) return YES;
    }
    return NO;
}

static BOOL SLGIsOverColoredOrPhotoSurface(UIView *v) {
    if (!v) return NO;
    UIWindow *win = v.window;
    CGFloat winW = win ? win.bounds.size.width : 400.0;
    CGFloat winH = win ? win.bounds.size.height : 844.0;

    // Walk up through card & cell hierarchy (including UICollectionViewCell / UITableViewCell, stopping at list containers)
    UIView *cur = v;
    for (int depth = 0; cur && depth < 10; depth++) {
        if ([cur isKindOfClass:UIScrollView.class] ||
            [cur isKindOfClass:UITableView.class] ||
            [cur isKindOfClass:UICollectionView.class] ||
            [cur isKindOfClass:UIWindow.class]) {
            break;
        }
        // Directly protect Spotify Search Browse colorful category cards ("音乐", "播客", "有声书", "现场活动", "为你打造")
        // even before bounds finish initial 0x0 layout!
        const char *cn = class_getName(cur.class);
        if (cn && (strstr(cn, "Browse_BrowsePageImpl") != NULL ||
                   strstr(cn, "BrowseStructure") != NULL ||
                   strstr(cn, "BrowseCategory") != NULL ||
                   strstr(cn, "CategoryCard") != NULL ||
                   strstr(cn, "GenreCard") != NULL)) {
            return YES;
        }
        // Skip checking full-screen or side-drawer height containers as "small colored/photo cards"
        if (SLGViewHasHighSatBg(cur)) {
            return YES;
        }

        if (depth > 0 && cur.bounds.size.width < winW * 0.78 && cur.bounds.size.height >= 40.0 && cur.bounds.size.height < winH * 0.45) {
            CGRect vInCur = [cur convertRect:v.bounds fromView:v];
            CGFloat vArea = vInCur.size.width * vInCur.size.height;
            if (vArea > 1.0) {
                for (UIView *sib in cur.subviews) {
                    if (sib == v || SLGIsInsideOwnView(sib) || sib.hidden || sib.alpha < 0.2) continue;
                    // Check colored card background sibling (e.g. Search category cards: Music, Podcasts, Audiobooks!)
                    if (SLGViewHasHighSatBg(sib) && sib.bounds.size.width >= cur.bounds.size.width * 0.75) {
                        CGRect inter = CGRectIntersection(vInCur, sib.frame);
                        if (!CGRectIsNull(inter) && (inter.size.width * inter.size.height) >= vArea * 0.45) {
                            return YES;
                        }
                    }
                    // Check large photo artwork directly underneath text (ignore small round profile avatars <= 58pt)
                    if ([sib isKindOfClass:UIImageView.class]) {
                        UIImageView *iv = (UIImageView *)sib;
                        if (iv.image && iv.bounds.size.width >= 68.0 && iv.bounds.size.height >= 68.0) {
                            CGRect inter = CGRectIntersection(vInCur, iv.frame);
                            if (!CGRectIsNull(inter) && (inter.size.width * inter.size.height) >= vArea * 0.50) {
                                return YES;
                            }
                        }
                    }
                    // Gradient scrim overlay on top of artwork cards
                    if ([sib.layer isKindOfClass:CAGradientLayer.class] && sib.layer.opacity > 0.15 &&
                        sib.bounds.size.width >= 68.0 && sib.bounds.size.height >= 40.0) {
                        CGRect inter = CGRectIntersection(vInCur, sib.frame);
                        if (!CGRectIsNull(inter) && (inter.size.width * inter.size.height) >= vArea * 0.50) {
                            return YES;
                        }
                    }
                }
            }
        }
        // Stop right after checking the enclosing cell
        if ([cur isKindOfClass:UICollectionViewCell.class] || [cur isKindOfClass:UITableViewCell.class]) {
            break;
        }
        cur = cur.superview;
    }
    return NO;
}

static BOOL SLGIsWhiteSearchBarCard(UIView *v, UIColor *origColor) {
    if (!v || !origColor) return NO;
    CGSize s = v.bounds.size;
    if (s.width < 220.0 || s.height < 34.0 || s.height > 58.0) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(origColor, &r, &g, &b, &a)) return NO;
    if (a < 0.90 || MIN(r, MIN(g, b)) < 0.94) return NO;
    // Detect Spotify's white "What do you want to listen to?" pill bar on the Search tab
    __block BOOL looksLikeSearchBar = NO;
    SLGForEachView(v, ^(UIView *sub, BOOL *stop) {
        if ([sub isKindOfClass:UILabel.class]) {
            NSString *txt = ((UILabel *)sub).text ?: @"";
            if ([txt containsString:@"想听什么"] || [txt.lowercaseString containsString:@"what do you want"] ||
                [txt containsString:@"搜索"] || [txt.lowercaseString containsString:@"search"]) {
                looksLikeSearchBar = YES;
                *stop = YES;
            }
        }
    });
    return looksLikeSearchBar;
}

static UIColor * _Nullable SLGMapDarkBgToLight(UIColor * _Nullable orig, UIView * _Nullable view) {
    if (!orig) return nil;
    if (view) {
        const char *cn = class_getName(view.class);
        if (cn && (strstr(cn, "Dimming") != NULL || strstr(cn, "Backdrop") != NULL)) {
            return nil; // Keep modal dimmers dark & translucent
        }
        // Give Spotify's pure-white Search bar a crisp Apple light-gray pill fill so it stands out cleanly on white!
        if (SLGIsWhiteSearchBarCard(view, orig)) {
            return [UIColor colorWithRed:0.925 green:0.925 blue:0.945 alpha:1.0];
        }
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(orig, &r, &g, &b, &a)) return nil;
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    // Only remap neutral/near-neutral surfaces; preserve colorful radio/album cards!
    if ((maxC - minC) > 0.09) return nil;
    CGFloat luma = 0.299 * r + 0.587 * g + 0.114 * b;

    // Spotify dark mode uses subtle translucent white fills (rgba(255,255,255, 0.05~0.24)) for quick-play cards & hairline dividers!
    // On a pure white canvas, translucent white becomes invisible -> mirror it to subtle translucent black (crisp Apple gray card/divider)!
    if (luma >= 0.85 && a >= 0.04 && a <= 0.26) {
        return [UIColor colorWithWhite:0.0 alpha:MIN(0.14, MAX(a * 0.95, 0.055))];
    }

    if (a < 0.55) return nil;
    if (luma > 0.32) return nil;

    if (luma <= 0.088) {
        // Primary Spotify canvas (#000000 / #121212) -> Pure crisp Apple White
        return [UIColor colorWithWhite:1.0 alpha:a];
    } else if (luma <= 0.175) {
        // Elevated Spotify cards (#181818 / #1F1F1F / #242424) -> Distinct Apple light card gray (#EFEFF4)
        return [UIColor colorWithRed:0.937 green:0.937 blue:0.957 alpha:a];
    } else {
        // Secondary quick-play cards & controls (#282828 ~ #505050) -> Crisp Apple pill gray (#E6E6EC)
        return [UIColor colorWithRed:0.902 green:0.902 blue:0.925 alpha:a];
    }
}

static UIColor * _Nullable SLGMapLightTextToDark(UIColor * _Nullable orig) {
    if (!orig) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!SLGIsColorVisible(orig, &r, &g, &b, &a)) return nil;
    if (a < 0.22) return nil;

    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    // Preserve Spotify green & colored accents!
    if ((maxC - minC) > 0.11) return nil;
    CGFloat luma = 0.299 * r + 0.587 * g + 0.114 * b;
    if (luma < 0.34) return nil;

    if (luma >= 0.72) {
        // Primary white titles & track names -> High-contrast Apple Jet Charcoal Black
        return [UIColor colorWithWhite:0.05 alpha:MIN(1.0, MAX(a, 0.95))];
    } else {
        // Secondary muted gray subtitles & icons -> High-contrast Charcoal Gray (WCAG AAA on white & #EFEFF4!)
        return [UIColor colorWithWhite:0.24 alpha:MIN(1.0, MAX(a, 0.88))];
    }
}

static NSAttributedString * _Nullable SLGMapAttributedTextToLight(NSAttributedString *orig) {
    if (!orig || orig.length == 0) return nil;
    __block BOOL changed = NO;
    NSMutableAttributedString *mut = [orig mutableCopy];
    [orig enumerateAttribute:NSForegroundColorAttributeName
                     inRange:NSMakeRange(0, orig.length)
                     options:0
                  usingBlock:^(id value, NSRange range, BOOL *stop) {
        if ([value isKindOfClass:UIColor.class]) {
            UIColor *mapped = SLGMapLightTextToDark((UIColor *)value);
            if (mapped) {
                [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
                changed = YES;
            }
        }
    }];
    return changed ? mut : nil;
}

// Fast 16x16 sampler to accurately detect thin-stroke & solid monochrome white icons (▶, +, ⚡, 🕒, ⚙, ♫)
// without EVER touching colorful album artwork or profile avatars!
static BOOL SLGIsSmallMonochromeWhiteIcon(UIImage * _Nullable img) {
    if (!img || !img.CGImage) return NO;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) return NO;
    CGSize ptSize = img.size;
    if (ptSize.width < 6.0 || ptSize.height < 6.0 || ptSize.width > 56.0 || ptSize.height > 56.0) {
        return NO;
    }
    NSNumber *cached = objc_getAssociatedObject(img, &kSLGIsWhiteIconCacheKey);
    if (cached) return cached.boolValue;

    const int dim = 16;
    uint8_t pixels[16 * 16 * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, dim, dim, 8, dim * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;

    CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), img.CGImage);
    CGContextRelease(ctx);

    int opaqueCount = 0;
    int whiteMonoCount = 0;
    for (int i = 0; i < dim * dim; i++) {
        uint8_t r = pixels[i * 4 + 0];
        uint8_t g = pixels[i * 4 + 1];
        uint8_t b = pixels[i * 4 + 2];
        uint8_t a = pixels[i * 4 + 3];
        if (a < 48) continue;
        opaqueCount++;
        int ur = MIN(255, (int)r * 255 / (int)a);
        int ug = MIN(255, (int)g * 255 / (int)a);
        int ub = MIN(255, (int)b * 255 / (int)a);
        int maxC = MAX(ur, MAX(ug, ub));
        int minC = MIN(ur, MIN(ug, ub));
        if (minC >= 150 && (maxC - minC) <= 36) {
            whiteMonoCount++;
        }
    }

    // Must have transparent background around the glyph (< 92% filled so solid white square photos are excluded)
    BOOL result = (opaqueCount >= 2 && opaqueCount <= (int)(dim * dim * 0.92) &&
                   ((float)whiteMonoCount / (float)opaqueCount) >= 0.85f);
    objc_setAssociatedObject(img, &kSLGIsWhiteIconCacheKey, @(result), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

static NSArray * _Nullable SLGMappedLightGradientColors(NSArray *origColors, CAGradientLayer *gl, UIView *owner) {
    if (origColors.count == 0 || !owner) return nil;
    if (SLGColorsArrayHasSpotifyGreen(origColors)) return nil; // Preserve green selected chips/buttons!

    UIWindow *win = owner.window;
    CGFloat winW = win ? win.bounds.size.width : 400.0;
    CGFloat w = MAX(gl.bounds.size.width, owner.bounds.size.width);
    CGFloat h = MAX(gl.bounds.size.height, owner.bounds.size.height);
    const char *ocn = class_getName(owner.class);
    BOOL isNamedHeaderGrad = (ocn && (strstr(ocn, "GradientView") != NULL ||
                                      strstr(ocn, "HeaderGradient") != NULL ||
                                      strstr(ocn, "HeaderBackground") != NULL ||
                                      strstr(ocn, "BackdropGradient") != NULL));
    BOOL insideCell = NO;
    for (UIView *p = owner.superview; p && p != win; p = p.superview) {
        if ([p isKindOfClass:UICollectionViewCell.class] || [p isKindOfClass:UITableViewCell.class]) {
            insideCell = YES;
            break;
        }
    }
    // Full-width top atmosphere headers (Liked Songs, Playlists, Albums, Artist headers, Home top wash)
    BOOL isWideAtmosphereHeader = ((w >= winW * 0.65 && h >= 72.0) ||
                                   (isNamedHeaderGrad && !insideCell) ||
                                   (origColors.count >= 4 && !insideCell && (w == 0.0 || w >= winW * 0.65)));

    BOOL changed = NO;
    NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:origColors.count];
    for (id cgObj in origColors) {
        CGColorRef cg = (__bridge CGColorRef)cgObj;
        UIColor *u = [UIColor colorWithCGColor:cg];
        CGFloat r = 0, g = 0, b = 0, a = 0;
        BOOL visible = SLGIsColorVisible(u, &r, &g, &b, &a);
        if (!visible) {
            [mapped addObject:cgObj];
            continue;
        }
        CGFloat maxC = MAX(r, MAX(g, b));
        CGFloat minC = MIN(r, MIN(g, b));
        CGFloat luma = 0.299 * r + 0.587 * g + 0.114 * b;

        if (isWideAtmosphereHeader) {
            if (luma <= 0.17 && (maxC - minC) <= 0.24) {
                // Dark bottom fade-out stop (#121212 / dark blue-black band) -> seamless pure white!
                changed = YES;
                [mapped addObject:(__bridge id)[UIColor colorWithWhite:1.0 alpha:a].CGColor];
            } else if (luma < 0.82) {
                // Pastel Apple Music atmosphere wash: blend 78% crisp white + 22% artwork hue
                // Keeps gentle album atmosphere while guaranteeing crisp contrast for jet-black header titles & icons!
                changed = YES;
                CGFloat pr = 0.78 + r * 0.22;
                CGFloat pg = 0.78 + g * 0.22;
                CGFloat pb = 0.78 + b * 0.22;
                [mapped addObject:(__bridge id)[UIColor colorWithRed:pr green:pg blue:pb alpha:a].CGColor];
            } else {
                [mapped addObject:cgObj];
            }
        } else {
            UIColor *m = SLGMapDarkBgToLight(u, owner);
            if (m) {
                changed = YES;
                [mapped addObject:(__bridge id)m.CGColor];
            } else if (luma < 0.25 && a <= 0.55) {
                changed = YES;
                [mapped addObject:(__bridge id)[UIColor colorWithWhite:1.0 alpha:a].CGColor];
            } else {
                [mapped addObject:cgObj];
            }
        }
    }
    return changed ? mapped : nil;
}

static void SLGApplyThemeToGradientLayer(CAGradientLayer *gl, UIView *owner) {
    if (!gl || !owner) return;
    if (gIsLightTheme) {
        if (SLGIsInProtectedDarkContext(owner) || SLGIsOverColoredOrPhotoSurface(owner)) {
            NSArray *origColors = objc_getAssociatedObject(gl, &kSLGOrigGradColorsKey);
            if (origColors) {
                gl.colors = origColors;
                objc_setAssociatedObject(gl, &kSLGOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return;
        }
        NSArray *origColors = objc_getAssociatedObject(gl, &kSLGOrigGradColorsKey);
        if (!origColors && gl.colors.count > 0) {
            origColors = [gl.colors copy];
        }
        if (origColors.count == 0) return;

        NSArray *mapped = SLGMappedLightGradientColors(origColors, gl, owner);
        if (mapped) {
            if (!objc_getAssociatedObject(gl, &kSLGOrigGradColorsKey)) {
                objc_setAssociatedObject(gl, &kSLGOrigGradColorsKey, origColors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            gl.colors = mapped;
        }
    } else {
        NSArray *origColors = objc_getAssociatedObject(gl, &kSLGOrigGradColorsKey);
        if (origColors) {
            gl.colors = origColors;
            objc_setAssociatedObject(gl, &kSLGOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void SLGRestoreEncoreIconColors(UIView *v) {
    if (!gEncoreIconCls || ![v isKindOfClass:gEncoreIconCls]) return;
    SEL setFgSel = NSSelectorFromString(@"setForegroundColor:");
    SEL setActSel = NSSelectorFromString(@"setActiveForegroundColor:");
    UIColor *origFg = objc_getAssociatedObject(v, &kSLGOrigIconFgKey);
    if (origFg && [v respondsToSelector:setFgSel]) {
        ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, setFgSel, origFg);
        objc_setAssociatedObject(v, &kSLGOrigIconFgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *origAct = objc_getAssociatedObject(v, &kSLGOrigIconActiveFgKey);
    if (origAct && [v respondsToSelector:setActSel]) {
        ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, setActSel, origAct);
        objc_setAssociatedObject(v, &kSLGOrigIconActiveFgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void SLGRestoreForegroundOnView(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)v;
        NSAttributedString *origAttr = objc_getAssociatedObject(lbl, &kSLGOrigAttrTextKey);
        if (origAttr) {
            lbl.attributedText = origAttr;
            objc_setAssociatedObject(lbl, &kSLGOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIColor *origTC = objc_getAssociatedObject(lbl, &kSLGOrigTextColorKey);
        if (origTC) {
            lbl.textColor = origTC;
            objc_setAssociatedObject(lbl, &kSLGOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    UIColor *origTint = objc_getAssociatedObject(v, &kSLGOrigTintColorKey);
    if (origTint) {
        v.tintColor = origTint;
        objc_setAssociatedObject(v, &kSLGOrigTintColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *origImg = objc_getAssociatedObject(v, &kSLGOrigImageKey);
        if (origImg) {
            ((UIImageView *)v).image = origImg;
            objc_setAssociatedObject(v, &kSLGOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([v isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)v;
        UIColor *origBTC = objc_getAssociatedObject(btn, &kSLGOrigBtnTitleColorKey);
        if (origBTC) {
            [btn setTitleColor:origBTC forState:UIControlStateNormal];
            objc_setAssociatedObject(btn, &kSLGOrigBtnTitleColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIImage *origImg = objc_getAssociatedObject(btn, &kSLGOrigImageKey);
        if (origImg) {
            [btn setImage:origImg forState:UIControlStateNormal];
            objc_setAssociatedObject(btn, &kSLGOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    SLGRestoreEncoreIconColors(v);
}

static void SLGRestoreOriginalThemeOnView(UIView *v) {
    UIColor *origBg = objc_getAssociatedObject(v, &kSLGOrigBgColorKey);
    if (origBg && !objc_getAssociatedObject(v, &kSLGNPKeepClearKey)) {
        v.backgroundColor = origBg;
    }
    objc_setAssociatedObject(v, &kSLGOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIColor *origLBg = objc_getAssociatedObject(v.layer, &kSLGOrigLayerBgKey);
    if (origLBg && !objc_getAssociatedObject(v.layer, &kSLGNPKeepClearKey)) {
        v.layer.backgroundColor = origLBg.CGColor;
    }
    objc_setAssociatedObject(v.layer, &kSLGOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    SLGRestoreForegroundOnView(v);

    if ([v isKindOfClass:UINavigationBar.class]) {
        UINavigationBar *nb = (UINavigationBar *)v;
        nb.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        for (UINavigationItem *item in nb.items) {
            if (item.backBarButtonItem) item.backBarButtonItem.tintColor = nil;
            for (UIBarButtonItem *bi in item.leftBarButtonItems) bi.tintColor = nil;
            for (UIBarButtonItem *bi in item.rightBarButtonItems) bi.tintColor = nil;
        }
    }

    if ([v.layer isKindOfClass:CAGradientLayer.class]) {
        NSArray *origColors = objc_getAssociatedObject(v.layer, &kSLGOrigGradColorsKey);
        if (origColors) {
            ((CAGradientLayer *)v.layer).colors = origColors;
            objc_setAssociatedObject(v.layer, &kSLGOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (CALayer *sl in v.layer.sublayers) {
        if ([sl isKindOfClass:CAGradientLayer.class]) {
            NSArray *origColors = objc_getAssociatedObject(sl, &kSLGOrigGradColorsKey);
            if (origColors) {
                ((CAGradientLayer *)sl).colors = origColors;
                objc_setAssociatedObject(sl, &kSLGOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}

static void SLGApplyLightThemeToEncoreIcon(UIView *v) {
    if (!gEncoreIconCls || ![v isKindOfClass:gEncoreIconCls]) return;
    SEL getFgSel = NSSelectorFromString(@"foregroundColor");
    SEL setFgSel = NSSelectorFromString(@"setForegroundColor:");
    SEL getActSel = NSSelectorFromString(@"activeForegroundColor");
    SEL setActSel = NSSelectorFromString(@"setActiveForegroundColor:");

    if ([v respondsToSelector:getFgSel] && [v respondsToSelector:setFgSel]) {
        UIColor *baseFg = objc_getAssociatedObject(v, &kSLGOrigIconFgKey) ?: ((UIColor *(*)(id, SEL))objc_msgSend)(v, getFgSel);
        UIColor *mappedFg = SLGMapLightTextToDark(baseFg);
        if (mappedFg) {
            if (!objc_getAssociatedObject(v, &kSLGOrigIconFgKey) && baseFg) {
                objc_setAssociatedObject(v, &kSLGOrigIconFgKey, baseFg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, setFgSel, mappedFg);
        }
    }
    if ([v respondsToSelector:getActSel] && [v respondsToSelector:setActSel]) {
        UIColor *baseAct = objc_getAssociatedObject(v, &kSLGOrigIconActiveFgKey) ?: ((UIColor *(*)(id, SEL))objc_msgSend)(v, getActSel);
        UIColor *mappedAct = SLGMapLightTextToDark(baseAct);
        if (mappedAct) {
            if (!objc_getAssociatedObject(v, &kSLGOrigIconActiveFgKey) && baseAct) {
                objc_setAssociatedObject(v, &kSLGOrigIconActiveFgKey, baseAct, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            ((void (*)(id, SEL, UIColor *))objc_msgSend)(v, setActSel, mappedAct);
        }
    }
}

static void SLGApplyThemeToSingleView(UIView *v) {
    if (!v || SLGIsInsideOwnView(v)) return;
    if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    const char *cn = class_getName(v.class);
    if (cn && (strstr(cn, "_UITabBar") != NULL || strstr(cn, "_UILiquidLens") != NULL)) return;

    BOOL prevApplying = gSLGThemeApplying;
    gSLGThemeApplying = YES;

    @try {
        if (!gIsLightTheme) {
            // Restore 100% original Spotify dark colors losslessly!
            SLGRestoreOriginalThemeOnView(v);
            return;
        }

        // Light Theme Mode Active!
        // If inside a protected dark screen (Full-Screen Player, Lyrics, Canvas, Device Picker),
        // actively RESTORE any colors that might have been remapped earlier!
        if (SLGIsInProtectedDarkContext(v)) {
            SLGRestoreOriginalThemeOnView(v);
            return;
        }

        // 1. Surface background remapping (skip Mini Player / Glass Sheet clear-protected views)
        if (!objc_getAssociatedObject(v, &kSLGNPKeepClearKey)) {
            UIColor *curBg = objc_getAssociatedObject(v, &kSLGOrigBgColorKey) ?: v.backgroundColor;
            UIColor *mappedBg = SLGMapDarkBgToLight(curBg, v);
            if (mappedBg) {
                if (!objc_getAssociatedObject(v, &kSLGOrigBgColorKey)) {
                    objc_setAssociatedObject(v, &kSLGOrigBgColorKey, curBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                v.backgroundColor = mappedBg;
            }
        }
        if (v.layer && !objc_getAssociatedObject(v.layer, &kSLGNPKeepClearKey)) {
            UIColor *curLBg = objc_getAssociatedObject(v.layer, &kSLGOrigLayerBgKey);
            if (!curLBg && v.layer.backgroundColor) {
                curLBg = [UIColor colorWithCGColor:v.layer.backgroundColor];
            }
            UIColor *mappedLBg = SLGMapDarkBgToLight(curLBg, v);
            if (mappedLBg) {
                if (!objc_getAssociatedObject(v.layer, &kSLGOrigLayerBgKey)) {
                    objc_setAssociatedObject(v.layer, &kSLGOrigLayerBgKey, curLBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                v.layer.backgroundColor = mappedLBg.CGColor;
            }
        }

        // 2. Gradient layer softening (including full-width Playlist/Album headers!)
        if ([v.layer isKindOfClass:CAGradientLayer.class]) {
            SLGApplyThemeToGradientLayer((CAGradientLayer *)v.layer, v);
        }
        for (CALayer *sl in v.layer.sublayers) {
            if ([sl isKindOfClass:CAGradientLayer.class]) {
                SLGApplyThemeToGradientLayer((CAGradientLayer *)sl, v);
            }
        }

        // 3. Text & Icons:
        //    If sitting on a colorful category card or photo artwork, RESTORE original white text/icons if previously flipped dark!
        if (SLGIsOverColoredOrPhotoSurface(v)) {
            SLGRestoreForegroundOnView(v);
            return;
        }

        // 3A. Spotify SPTEncoreIconView (Sidebar icons, Create menu icons, Playlist back/download icons, Settings icons!)
        if (gEncoreIconCls && [v isKindOfClass:gEncoreIconCls]) {
            SLGApplyLightThemeToEncoreIcon(v);
        }

        // Order matters! Set textColor FIRST, then attributedText so rich green/colored spans are preserved!
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)v;
            UIColor *baseTC = objc_getAssociatedObject(lbl, &kSLGOrigTextColorKey) ?: lbl.textColor;
            UIColor *mappedTC = SLGMapLightTextToDark(baseTC);
            if (mappedTC) {
                if (!objc_getAssociatedObject(lbl, &kSLGOrigTextColorKey)) {
                    objc_setAssociatedObject(lbl, &kSLGOrigTextColorKey, baseTC, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                lbl.textColor = mappedTC;
            }
            NSAttributedString *baseAttr = objc_getAssociatedObject(lbl, &kSLGOrigAttrTextKey) ?: lbl.attributedText;
            if (baseAttr.length > 0) {
                NSAttributedString *mappedAttr = SLGMapAttributedTextToLight(baseAttr);
                if (mappedAttr) {
                    if (!objc_getAssociatedObject(lbl, &kSLGOrigAttrTextKey)) {
                        objc_setAssociatedObject(lbl, &kSLGOrigAttrTextKey, [baseAttr copy], OBJC_ASSOCIATION_COPY_NONATOMIC);
                    }
                    lbl.attributedText = mappedAttr;
                }
            }
        } else if ([v isKindOfClass:UINavigationBar.class]) {
            UINavigationBar *nb = (UINavigationBar *)v;
            nb.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
            UIColor *darkInk = [UIColor colorWithWhite:0.06 alpha:1.0];
            if (!objc_getAssociatedObject(nb, &kSLGOrigTintColorKey) && nb.tintColor) {
                objc_setAssociatedObject(nb, &kSLGOrigTintColorKey, nb.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            nb.tintColor = darkInk;
            for (UINavigationItem *item in nb.items) {
                if (item.backBarButtonItem) item.backBarButtonItem.tintColor = darkInk;
                for (UIBarButtonItem *bi in item.leftBarButtonItems) bi.tintColor = darkInk;
                for (UIBarButtonItem *bi in item.rightBarButtonItems) bi.tintColor = darkInk;
            }
            SLGForEachView(nb, ^(UIView *sub, BOOL *stopN) {
                if (SLGIsInsideOwnView(sub)) return;
                if ([sub isKindOfClass:UIButton.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) {
                    sub.tintColor = darkInk;
                }
            });
        } else if ([v isKindOfClass:UITextView.class]) {
            UITextView *tv = (UITextView *)v;
            UIColor *mappedTC = SLGMapLightTextToDark(tv.textColor);
            if (mappedTC) tv.textColor = mappedTC;
            if (tv.attributedText.length > 0) {
                NSAttributedString *ma = SLGMapAttributedTextToLight(tv.attributedText);
                if (ma) tv.attributedText = ma;
            }
        }

        // Also remap small monochrome white CAShapeLayer vector icons (sidebar & Encore icons!)
        if (v.bounds.size.width <= 56.0 && v.bounds.size.height <= 56.0) {
            NSMutableArray<CALayer *> *layersToCheck = [NSMutableArray array];
            if (v.layer) [layersToCheck addObject:v.layer];
            for (CALayer *sl in v.layer.sublayers) [layersToCheck addObject:sl];
            for (CALayer *l in layersToCheck) {
                if ([l isKindOfClass:CAShapeLayer.class]) {
                    CAShapeLayer *sh = (CAShapeLayer *)l;
                    if (sh.fillColor) {
                        UIColor *fc = [UIColor colorWithCGColor:sh.fillColor];
                        UIColor *m = SLGMapLightTextToDark(fc);
                        if (m) sh.fillColor = m.CGColor;
                    }
                    if (sh.strokeColor) {
                        UIColor *sc = [UIColor colorWithCGColor:sh.strokeColor];
                        UIColor *m = SLGMapLightTextToDark(sc);
                        if (m) sh.strokeColor = m.CGColor;
                    }
                }
            }
        }

        if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            UIImage *baseImg = objc_getAssociatedObject(iv, &kSLGOrigImageKey) ?: iv.image;
            if (SLGIsSmallMonochromeWhiteIcon(baseImg)) {
                if (!objc_getAssociatedObject(iv, &kSLGOrigImageKey)) {
                    objc_setAssociatedObject(iv, &kSLGOrigImageKey, baseImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (!objc_getAssociatedObject(iv, &kSLGOrigTintColorKey) && iv.tintColor) {
                    objc_setAssociatedObject(iv, &kSLGOrigTintColorKey, iv.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                iv.image = [baseImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                iv.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
            } else if (baseImg && baseImg.renderingMode == UIImageRenderingModeAlwaysTemplate &&
                       baseImg.size.width <= 56.0 && baseImg.size.height <= 56.0) {
                UIColor *effTint = iv.tintColor;
                UIColor *mappedTint = SLGMapLightTextToDark(effTint);
                if (mappedTint) {
                    if (!objc_getAssociatedObject(iv, &kSLGOrigTintColorKey) && effTint) {
                        objc_setAssociatedObject(iv, &kSLGOrigTintColorKey, effTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    iv.tintColor = mappedTint;
                }
            } else {
                UIColor *baseTint = objc_getAssociatedObject(iv, &kSLGOrigTintColorKey) ?: iv.tintColor;
                UIColor *mappedTint = SLGMapLightTextToDark(baseTint);
                if (mappedTint) {
                    if (!objc_getAssociatedObject(iv, &kSLGOrigTintColorKey)) {
                        objc_setAssociatedObject(iv, &kSLGOrigTintColorKey, baseTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    iv.tintColor = mappedTint;
                }
            }
        } else if ([v isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)v;
            UIColor *baseBTC = objc_getAssociatedObject(btn, &kSLGOrigBtnTitleColorKey) ?: [btn titleColorForState:UIControlStateNormal];
            UIColor *mappedBTC = SLGMapLightTextToDark(baseBTC);
            if (mappedBTC) {
                if (!objc_getAssociatedObject(btn, &kSLGOrigBtnTitleColorKey)) {
                    objc_setAssociatedObject(btn, &kSLGOrigBtnTitleColorKey, baseBTC, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                [btn setTitleColor:mappedBTC forState:UIControlStateNormal];
            }
            NSAttributedString *btnAttr = [btn attributedTitleForState:UIControlStateNormal];
            if (btnAttr.length > 0) {
                NSAttributedString *mappedBA = SLGMapAttributedTextToLight(btnAttr);
                if (mappedBA) [btn setAttributedTitle:mappedBA forState:UIControlStateNormal];
            }
            if (@available(iOS 15.0, *)) {
                UIButtonConfiguration *cfg = btn.configuration;
                if (cfg && cfg.baseForegroundColor) {
                    UIColor *mappedCfg = SLGMapLightTextToDark(cfg.baseForegroundColor);
                    if (mappedCfg) {
                        UIButtonConfiguration *copyCfg = [cfg copy];
                        copyCfg.baseForegroundColor = mappedCfg;
                        btn.configuration = copyCfg;
                    }
                }
            }
            UIImage *baseImg = objc_getAssociatedObject(btn, &kSLGOrigImageKey) ?: [btn imageForState:UIControlStateNormal];
            if (SLGIsSmallMonochromeWhiteIcon(baseImg)) {
                if (!objc_getAssociatedObject(btn, &kSLGOrigImageKey)) {
                    objc_setAssociatedObject(btn, &kSLGOrigImageKey, baseImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (!objc_getAssociatedObject(btn, &kSLGOrigTintColorKey) && btn.tintColor) {
                    objc_setAssociatedObject(btn, &kSLGOrigTintColorKey, btn.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                [btn setImage:[baseImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
                btn.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
                if (btn.imageView) btn.imageView.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
            } else {
                UIColor *baseTint = objc_getAssociatedObject(btn, &kSLGOrigTintColorKey) ?: btn.tintColor;
                UIColor *mappedTint = SLGMapLightTextToDark(baseTint);
                if (mappedTint) {
                    if (!objc_getAssociatedObject(btn, &kSLGOrigTintColorKey)) {
                        objc_setAssociatedObject(btn, &kSLGOrigTintColorKey, baseTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    btn.tintColor = mappedTint;
                    if (btn.imageView) btn.imageView.tintColor = mappedTint;
                }
            }
        } else if ([v isKindOfClass:UITextField.class]) {
            UITextField *tf = (UITextField *)v;
            UIColor *mappedTC = SLGMapLightTextToDark(tf.textColor);
            if (mappedTC) tf.textColor = mappedTC;
        } else if (cn && (strstr(cn, "Header") != NULL || strstr(cn, "Toolbar") != NULL ||
                          strstr(cn, "BarButton") != NULL || strstr(cn, "Navigation") != NULL ||
                          [v isKindOfClass:UIControl.class])) {
            UIColor *baseTint = objc_getAssociatedObject(v, &kSLGOrigTintColorKey) ?: v.tintColor;
            UIColor *mappedTint = SLGMapLightTextToDark(baseTint);
            if (mappedTint) {
                if (!objc_getAssociatedObject(v, &kSLGOrigTintColorKey)) {
                    objc_setAssociatedObject(v, &kSLGOrigTintColorKey, baseTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                v.tintColor = mappedTint;
            }
        }
    } @catch (NSException *ex) {
        // Safely ignore individual view exceptions
    } @finally {
        gSLGThemeApplying = prevApplying;
    }
}

static void SLGUpdateStatusBarRecursive(UIViewController *vc) {
    if (!vc) return;
    [vc setNeedsStatusBarAppearanceUpdate];
    if (vc.presentedViewController) SLGUpdateStatusBarRecursive(vc.presentedViewController);
    for (UIViewController *child in vc.childViewControllers) {
        SLGUpdateStatusBarRecursive(child);
    }
}

static void SLGRefreshThemeAcrossAllWindows(BOOL animated) {
    void (^work)(void) = ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                w.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
                SLGForEachView(w, ^(UIView *v, BOOL *stop) {
                    if ([v isKindOfClass:UITabBar.class]) {
                        SLGStyleUITabBar((UITabBar *)v);
                        return;
                    }
                    if ([v isKindOfClass:SLGGlassCircleButton.class]) {
                        [(SLGGlassCircleButton *)v applyCurrentTheme];
                        return;
                    }
                    if (SLGIsMarkedOwnView(v)) {
                        if ([v isKindOfClass:UIVisualEffectView.class]) {
                            v.overrideUserInterfaceStyle = SLGTargetInterfaceStyle();
                        }
                        return;
                    }
                    SLGApplyThemeToSingleView(v);
                    NSString *cls = NSStringFromClass(v.class);
                    if ([cls containsString:@"HomeHeaderView"] || [cls containsString:@"FilterBarView"]) {
                        SLGStyleHeaderOrBar(v);
                    }
                });
                if (gActiveNowPlayingHost && gActiveNowPlayingHost.window == w) {
                    SLGStyleNowPlayingBar(gActiveNowPlayingHost);
                }
                if (w.rootViewController) {
                    SLGUpdateStatusBarRecursive(w.rootViewController);
                }
            }
        }
    };

    UIWindow *animWin = nil;
    if (animated) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) {
                UIWindowScene *ws = (UIWindowScene *)s;
                animWin = ws.windows.firstObject;
                if (animWin) break;
            }
        }
    }

    if (animated && animWin) {
        [UIView transitionWithView:animWin
                          duration:0.25
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                        animations:work
                        completion:nil];
    } else {
        work();
    }
}

static void SLGSyncSystemThemeIfChanged(BOOL animated) {
    BOOL nowLight = (SLGCurrentSystemInterfaceStyle() == UIUserInterfaceStyleLight);
    if (nowLight != gIsLightTheme) {
        gIsLightTheme = nowLight;
        SLGLog(@"System Appearance Switched -> %@ Mode!", gIsLightTheme ? @"LIGHT (White)" : @"DARK (Black)");
        SLGRefreshThemeAcrossAllWindows(animated);
    }
}

static void SLGInstallAdaptiveThemeHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gEncoreIconCls = NSClassFromString(@"SPTEncoreIconView");

        // 1. UILabel.setTextColor: (Only remap once mounted in window so full-screen player & colored cards are never pre-darkened!)
        {
            SEL sel = @selector(setTextColor:);
            Method m = class_getInstanceMethod(UILabel.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UILabel *selfObj, UIColor *color) {
                    if (gIsLightTheme && !gSLGThemeApplying && !SLGIsInsideOwnView(selfObj)) {
                        if (color && selfObj.window && !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                            UIColor *mapped = SLGMapLightTextToDark(color);
                            if (mapped) {
                                objc_setAssociatedObject(selfObj, &kSLGOrigTextColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                color = mapped;
                            } else {
                                objc_setAssociatedObject(selfObj, &kSLGOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                        } else {
                            objc_setAssociatedObject(selfObj, &kSLGOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIColor *))orig)(selfObj, sel, color);
                });
                if (!class_addMethod(UILabel.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 2. UILabel.setAttributedText: (Crucial for Spotify SPTEncoreLabel!)
        {
            SEL sel = @selector(setAttributedText:);
            Method m = class_getInstanceMethod(UILabel.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UILabel *selfObj, NSAttributedString *attr) {
                    if (gIsLightTheme && !gSLGThemeApplying && !SLGIsInsideOwnView(selfObj)) {
                        if (attr.length > 0 && selfObj.window && !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                            NSAttributedString *mapped = SLGMapAttributedTextToLight(attr);
                            if (mapped) {
                                objc_setAssociatedObject(selfObj, &kSLGOrigAttrTextKey, [attr copy], OBJC_ASSOCIATION_COPY_NONATOMIC);
                                attr = mapped;
                            } else {
                                objc_setAssociatedObject(selfObj, &kSLGOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                        } else {
                            objc_setAssociatedObject(selfObj, &kSLGOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                    }
                    if (orig) ((void (*)(id, SEL, NSAttributedString *))orig)(selfObj, sel, attr);
                });
                if (!class_addMethod(UILabel.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 3. UIView.setTintColor: (Template icons)
        {
            SEL sel = @selector(setTintColor:);
            Method m = class_getInstanceMethod(UIView.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UIView *selfObj, UIColor *color) {
                    if (gIsLightTheme && !gSLGThemeApplying && color && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        ([selfObj isKindOfClass:UIImageView.class] || [selfObj isKindOfClass:UIButton.class]) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        UIColor *mapped = SLGMapLightTextToDark(color);
                        if (mapped) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigTintColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            color = mapped;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIColor *))orig)(selfObj, sel, color);
                });
                if (!class_addMethod(UIView.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4. UIButton.setTitleColor:forState:
        {
            SEL sel = @selector(setTitleColor:forState:);
            Method m = class_getInstanceMethod(UIButton.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UIButton *selfObj, UIColor *color, UIControlState state) {
                    if (gIsLightTheme && !gSLGThemeApplying && color && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        UIColor *mapped = SLGMapLightTextToDark(color);
                        if (mapped) {
                            if (state == UIControlStateNormal) {
                                objc_setAssociatedObject(selfObj, &kSLGOrigBtnTitleColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                            color = mapped;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIColor *, UIControlState))orig)(selfObj, sel, color, state);
                });
                if (!class_addMethod(UIButton.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4B. UIImageView.setImage: (Real-time conversion of async-loaded white PNG & Template icons!)
        {
            SEL sel = @selector(setImage:);
            Method m = class_getInstanceMethod(UIImageView.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UIImageView *selfObj, UIImage *img) {
                    BOOL convertedToDark = NO;
                    if (gIsLightTheme && !gSLGThemeApplying && img && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        if (SLGIsSmallMonochromeWhiteIcon(img)) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                            convertedToDark = YES;
                        } else if (img.renderingMode == UIImageRenderingModeAlwaysTemplate &&
                                   img.size.width <= 48.0 && img.size.height <= 48.0 &&
                                   SLGMapLightTextToDark(selfObj.tintColor) != nil) {
                            convertedToDark = YES;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIImage *))orig)(selfObj, sel, img);
                    if (convertedToDark) {
                        BOOL prev = gSLGThemeApplying;
                        gSLGThemeApplying = YES;
                        if (!objc_getAssociatedObject(selfObj, &kSLGOrigTintColorKey) && selfObj.tintColor) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigTintColorKey, selfObj.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        selfObj.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
                        gSLGThemeApplying = prev;
                    }
                });
                if (!class_addMethod(UIImageView.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4C. UIButton.setImage:forState: (Mini Player ▶/⏸, sidebar & toolbar icons!)
        {
            SEL sel = @selector(setImage:forState:);
            Method m = class_getInstanceMethod(UIButton.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UIButton *selfObj, UIImage *img, UIControlState state) {
                    BOOL convertedToDark = NO;
                    if (gIsLightTheme && !gSLGThemeApplying && img && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        if (SLGIsSmallMonochromeWhiteIcon(img)) {
                            if (state == UIControlStateNormal) {
                                objc_setAssociatedObject(selfObj, &kSLGOrigImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                            img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                            convertedToDark = YES;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIImage *, UIControlState))orig)(selfObj, sel, img, state);
                    if (convertedToDark) {
                        BOOL prev = gSLGThemeApplying;
                        gSLGThemeApplying = YES;
                        if (!objc_getAssociatedObject(selfObj, &kSLGOrigTintColorKey) && selfObj.tintColor) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigTintColorKey, selfObj.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        selfObj.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
                        if (selfObj.imageView) selfObj.imageView.tintColor = [UIColor colorWithWhite:0.08 alpha:1.0];
                        gSLGThemeApplying = prev;
                    }
                });
                if (!class_addMethod(UIButton.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4D. UIButton.setAttributedTitle:forState:
        {
            SEL sel = @selector(setAttributedTitle:forState:);
            Method m = class_getInstanceMethod(UIButton.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(UIButton *selfObj, NSAttributedString *attr, UIControlState state) {
                    if (gIsLightTheme && !gSLGThemeApplying && attr.length > 0 && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        NSAttributedString *mapped = SLGMapAttributedTextToLight(attr);
                        if (mapped) attr = mapped;
                    }
                    if (orig) ((void (*)(id, SEL, NSAttributedString *, UIControlState))orig)(selfObj, sel, attr, state);
                });
                if (!class_addMethod(UIButton.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4E. SPTEncoreIconView.setForegroundColor: & setActiveForegroundColor: (Sidebar, Create menu & Playlist vector icons!)
        if (gEncoreIconCls) {
            SEL fgSel = NSSelectorFromString(@"setForegroundColor:");
            Method fgM = class_getInstanceMethod(gEncoreIconCls, fgSel);
            if (fgM) {
                const char *types = method_getTypeEncoding(fgM);
                __block IMP orig = method_getImplementation(fgM);
                IMP imp = imp_implementationWithBlock(^(UIView *selfObj, UIColor *color) {
                    if (gIsLightTheme && !gSLGThemeApplying && color && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        UIColor *mapped = SLGMapLightTextToDark(color);
                        if (mapped) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigIconFgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            color = mapped;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIColor *))orig)(selfObj, fgSel, color);
                });
                if (!class_addMethod(gEncoreIconCls, fgSel, imp, types)) orig = method_setImplementation(fgM, imp);
            }

            SEL actSel = NSSelectorFromString(@"setActiveForegroundColor:");
            Method actM = class_getInstanceMethod(gEncoreIconCls, actSel);
            if (actM) {
                const char *types = method_getTypeEncoding(actM);
                __block IMP orig = method_getImplementation(actM);
                IMP imp = imp_implementationWithBlock(^(UIView *selfObj, UIColor *color) {
                    if (gIsLightTheme && !gSLGThemeApplying && color && selfObj.window && !SLGIsInsideOwnView(selfObj) &&
                        !SLGIsInProtectedDarkContext(selfObj) && !SLGIsOverColoredOrPhotoSurface(selfObj)) {
                        UIColor *mapped = SLGMapLightTextToDark(color);
                        if (mapped) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigIconActiveFgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            color = mapped;
                        }
                    }
                    if (orig) ((void (*)(id, SEL, UIColor *))orig)(selfObj, actSel, color);
                });
                if (!class_addMethod(gEncoreIconCls, actSel, imp, types)) orig = method_setImplementation(actM, imp);
            }
        }

        // 4F. CAGradientLayer.setColors: (Live pastel atmosphere conversion for async Playlist/Album headers!)
        {
            SEL sel = @selector(setColors:);
            Method m = class_getInstanceMethod(CAGradientLayer.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(CAGradientLayer *selfObj, NSArray *colors) {
                    if (gIsLightTheme && !gSLGThemeApplying && colors.count > 0) {
                        UIView *owner = nil;
                        CALayer *curL = selfObj;
                        for (int k = 0; curL && k < 3; k++) {
                            if ([curL.delegate isKindOfClass:UIView.class]) {
                                owner = (UIView *)curL.delegate;
                                break;
                            }
                            curL = curL.superlayer;
                        }
                        if (owner && !SLGIsInsideOwnView(owner) &&
                            !SLGIsInProtectedDarkContext(owner) && !SLGIsOverColoredOrPhotoSurface(owner)) {
                            const char *ocn = class_getName(owner.class);
                            BOOL isGradView = (ocn && strstr(ocn, "GradientView") != NULL);
                            if (owner.window || isGradView) {
                                NSArray *mapped = SLGMappedLightGradientColors(colors, selfObj, owner);
                                if (mapped) {
                                    objc_setAssociatedObject(selfObj, &kSLGOrigGradColorsKey, [colors copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                    colors = mapped;
                                } else {
                                    objc_setAssociatedObject(selfObj, &kSLGOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                }
                            }
                        }
                    }
                    if (orig) ((void (*)(id, SEL, NSArray *))orig)(selfObj, sel, colors);
                });
                if (!class_addMethod(CAGradientLayer.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 5. UIView.didMoveToWindow (Catch newly recycled cells / controls whose colors were set before entering window!)
        SLGSwizzleVoidNoArg(UIView.class, @selector(didMoveToWindow), ^(id selfObj) {
            if (!gIsLightTheme || gSLGThemeApplying) return;
            UIView *v = (UIView *)selfObj;
            if (!v.window || SLGIsInsideOwnView(v)) return;
            SLGApplyThemeToSingleView(v);
        });

        // 6. UIViewController.preferredStatusBarStyle (Black time/battery/signal in Light Mode, White in Dark & Full-Screen Player!)
        {
            SEL sel = @selector(preferredStatusBarStyle);
            Method m = class_getInstanceMethod(UIViewController.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^UIStatusBarStyle(UIViewController *selfObj) {
                    if (gIsLightTheme && !SLGIsProtectedDarkVC(selfObj)) {
                        return UIStatusBarStyleDarkContent;
                    }
                    return orig ? ((UIStatusBarStyle (*)(id, SEL))orig)(selfObj, sel) : UIStatusBarStyleLightContent;
                });
                if (!class_addMethod(UIViewController.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 7. Live system Dark/Light toggle detection via UIWindow.traitCollectionDidChange: & foreground notifications
        SLGSwizzleVoidOneObjArg(UIWindow.class, @selector(traitCollectionDidChange:), ^(id selfObj, id prevTraits) {
            dispatch_async(dispatch_get_main_queue(), ^{
                SLGSyncSystemThemeIfChanged(YES);
            });
        });

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *note) {
            SLGSyncSystemThemeIfChanged(NO);
        }];
    });
}

static void SLGInstallAntiRevertBackgroundShield(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 1. Unified UIView.setBackgroundColor: handles BOTH Mini Player transparent shield AND Light Mode surface mapping!
        Method vm = class_getInstanceMethod(UIView.class, @selector(setBackgroundColor:));
        if (vm) {
            const char *types = method_getTypeEncoding(vm);
            __block IMP origIMP = method_getImplementation(vm);
            IMP newIMP = imp_implementationWithBlock(^(UIView *selfObj, UIColor *color) {
                if (color && SLGIsSpotifyGreen(color)) {
                    // When a filter chip becomes selected (Spotify Green), clear any stale neutral cache & hide glass immediately so green pops!
                    objc_setAssociatedObject(selfObj, &kSLGOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    UIVisualEffectView *chipGlass = objc_getAssociatedObject(selfObj, &kChipGlassPaneKey);
                    if (chipGlass) chipGlass.hidden = YES;
                }
                if (color && color != UIColor.clearColor && objc_getAssociatedObject(selfObj, &kSLGNPKeepClearKey)) {
                    if (!SLGIsSpotifyGreen(color)) {
                        color = UIColor.clearColor;
                    }
                } else if (gIsLightTheme && !gSLGThemeApplying && !SLGIsInsideOwnView(selfObj) &&
                           !SLGIsInProtectedDarkContext(selfObj)) {
                    if (color) {
                        UIColor *mapped = SLGMapDarkBgToLight(color, selfObj);
                        if (mapped) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigBgColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            color = mapped;
                        } else {
                            // CRITICAL: clear stale cached neutral origBg whenever Spotify switches a view to a vibrant/new color (e.g. Selected Green Pill)!
                            objc_setAssociatedObject(selfObj, &kSLGOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                    } else {
                        objc_setAssociatedObject(selfObj, &kSLGOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
                if (origIMP) {
                    ((void (*)(id, SEL, UIColor *))origIMP)(selfObj, @selector(setBackgroundColor:), color);
                }
            });
            if (!class_addMethod(UIView.class, @selector(setBackgroundColor:), newIMP, types)) {
                origIMP = method_setImplementation(vm, newIMP);
            }
        }

        // 2. Unified CALayer.setBackgroundColor: handles BOTH Mini Player layer shield AND Light Mode layer mapping!
        Method lm = class_getInstanceMethod(CALayer.class, @selector(setBackgroundColor:));
        if (lm) {
            const char *types = method_getTypeEncoding(lm);
            __block IMP origIMP = method_getImplementation(lm);
            IMP newIMP = imp_implementationWithBlock(^(CALayer *selfObj, CGColorRef cgColor) {
                UIColor *mappedHold = nil;
                if (cgColor && objc_getAssociatedObject(selfObj, &kSLGNPKeepClearKey)) {
                    if (CGColorGetAlpha(cgColor) > 0.02) {
                        UIColor *u = [UIColor colorWithCGColor:cgColor];
                        if (!SLGIsSpotifyGreen(u)) {
                            cgColor = NULL;
                        }
                    }
                } else if (gIsLightTheme && !gSLGThemeApplying && cgColor) {
                    UIView *owner = [selfObj.delegate isKindOfClass:UIView.class] ? (UIView *)selfObj.delegate : nil;
                    if (owner) {
                        UIColor *origU = [UIColor colorWithCGColor:cgColor];
                        if (SLGIsSpotifyGreen(origU)) {
                            objc_setAssociatedObject(selfObj, &kSLGOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            UIVisualEffectView *chipGlass = objc_getAssociatedObject(owner, &kChipGlassPaneKey);
                            if (chipGlass) chipGlass.hidden = YES;
                        } else if (!SLGIsInsideOwnView(owner) && !SLGIsInProtectedDarkContext(owner)) {
                            mappedHold = SLGMapDarkBgToLight(origU, owner);
                            if (mappedHold) {
                                objc_setAssociatedObject(selfObj, &kSLGOrigLayerBgKey, origU, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                cgColor = mappedHold.CGColor;
                            } else {
                                objc_setAssociatedObject(selfObj, &kSLGOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                        }
                    }
                } else if (!gSLGThemeApplying && !cgColor) {
                    objc_setAssociatedObject(selfObj, &kSLGOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (origIMP) {
                    ((void (*)(id, SEL, CGColorRef))origIMP)(selfObj, @selector(setBackgroundColor:), cgColor);
                }
            });
            if (!class_addMethod(CALayer.class, @selector(setBackgroundColor:), newIMP, types)) {
                origIMP = method_setImplementation(lm, newIMP);
            }
        }
    });
}

static void SLGInstallSheetPresentationHook(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 1. Lightweight touch tracker to distinguish genuine user tap on TabBar vs ghost auto-re-present loop
        SEL sendEvSel = @selector(sendEvent:);
        Method em = class_getInstanceMethod(UIWindow.class, sendEvSel);
        if (em) {
            const char *eTypes = method_getTypeEncoding(em);
            __block IMP origSendEvent = method_getImplementation(em);
            IMP newSendEvent = imp_implementationWithBlock(^(UIWindow *selfObj, UIEvent *event) {
                if (event.type == UIEventTypeTouches) {
                    for (UITouch *t in event.allTouches) {
                        if (t.phase == UITouchPhaseBegan) {
                            CGPoint pt = [t locationInView:selfObj];
                            CGFloat winH = selfObj.bounds.size.height;
                            CGFloat winW = selfObj.bounds.size.width;
                            gLastTouchBeganTime = CACurrentMediaTime();
                            gLastTouchInTabBarZone = (pt.y >= winH - 115.0 || (winH >= 700.0 && winW >= 600.0 && pt.y <= 100.0));
                            // Precisely distinguish TabBar ("Create" tab) from Mini Player Speaker button using real UITabBar geometry!
                            BOOL inExactTabBar = NO;
                            UITabBar *tb = gActiveTabBar;
                            if (tb && tb.window == selfObj && !tb.hidden && tb.alpha > 0.05) {
                                CGRect tbRect = [selfObj convertRect:tb.bounds fromView:tb];
                                inExactTabBar = CGRectContainsPoint(CGRectInset(tbRect, -4.0, -4.0), pt);
                            } else {
                                inExactTabBar = (pt.y >= winH - 92.0 || (winH >= 700.0 && winW >= 600.0 && pt.y <= 92.0));
                            }
                            gLastTouchInCreateTabZone = inExactTabBar;
                            break;
                        }
                    }
                }
                if (origSendEvent) {
                    ((void (*)(id, SEL, id))origSendEvent)(selfObj, sendEvSel, event);
                }
            });
            if (!class_addMethod(UIWindow.class, sendEvSel, newSendEvent, eTypes)) {
                origSendEvent = method_setImplementation(em, newSendEvent);
            }
        }

        // 2. Track sheet dismissals so ghost auto-re-present loops are caught immediately
        SEL dismSel = @selector(dismissViewControllerAnimated:completion:);
        Method dm = class_getInstanceMethod(UIViewController.class, dismSel);
        if (dm) {
            const char *dTypes = method_getTypeEncoding(dm);
            __block IMP origDismiss = method_getImplementation(dm);
            IMP newDismiss = imp_implementationWithBlock(^(UIViewController *selfObj, BOOL flag, void (^completion)(void)) {
                NSString *selfCls = NSStringFromClass(selfObj.class);
                NSString *presCls = selfObj.presentedViewController ? NSStringFromClass(selfObj.presentedViewController.class) : @"";
                if ([selfCls containsString:@"NavigationUI_SheetImpl"] || [presCls containsString:@"NavigationUI_SheetImpl"] ||
                    [selfCls containsString:@"CreateMenu"] || [presCls containsString:@"CreateMenu"]) {
                    gLastSheetDismissTime = CACurrentMediaTime();
                    if (gCreateMenuPresented) {
                        SLGSetMiniPlayerHiddenForCreateMenu(NO);
                    }
                }
                if (origDismiss) {
                    ((void (*)(id, SEL, BOOL, id))origDismiss)(selfObj, dismSel, flag, completion);
                }
                if (gCreateMenuPresented) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        SLGSetMiniPlayerHiddenForCreateMenu(NO);
                        if (gActiveNowPlayingHost) SLGStyleNowPlayingBar(gActiveNowPlayingHost);
                    });
                }
            });
            if (!class_addMethod(UIViewController.class, dismSel, newDismiss, dTypes)) {
                origDismiss = method_setImplementation(dm, newDismiss);
            }
        }

        // 3. Intercept presentViewController: to style sheets AND block ghost re-present loop after outside tap
        SEL presSel = @selector(presentViewController:animated:completion:);
        Method m = class_getInstanceMethod(UIViewController.class, presSel);
        if (!m) return;

        const char *types = method_getTypeEncoding(m);
        __block IMP origIMP = method_getImplementation(m);
        __block int logCount = 0;
        __block int ghostBlockCount = 0;

        IMP newIMP = imp_implementationWithBlock(^(UIViewController *selfObj, UIViewController *vcToPresent, BOOL flag, void (^completion)(void)) {
            if (!vcToPresent) {
                if (origIMP) ((void (*)(id, SEL, id, BOOL, id))origIMP)(selfObj, presSel, vcToPresent, flag, completion);
                return;
            }

            NSString *vcClsName = NSStringFromClass(vcToPresent.class);
            BOOL isSpotifySheet = ([vcClsName containsString:@"NavigationUI_SheetImpl"] || [vcClsName containsString:@"CreateMenu"]);

            if (isSpotifySheet) {
                CFTimeInterval now = CACurrentMediaTime();
                BOOL recentlyDismissed = (gLastSheetDismissTime > 0 && (now - gLastSheetDismissTime) < 0.90);
                // Any genuine new user tap after dismissal (TabBar OR Mini Player speaker icon) is allowed immediately;
                // only automated ghost re-presents with NO fresh user tap are blocked!
                BOOL freshUserTapAfterDismiss = (gLastTouchBeganTime > gLastSheetDismissTime + 0.04);
                if (recentlyDismissed && !freshUserTapAfterDismiss) {
                    if (ghostBlockCount < 3) {
                        ghostBlockCount++;
                        NSArray<NSString *> *stack = NSThread.callStackSymbols;
                        NSUInteger limit = MIN(stack.count, 10);
                        SLGLog(@"Blocked ghost sheet re-present! vc=%@ dt=%.2fs stack:\n%@",
                               vcClsName, now - gLastSheetDismissTime,
                               [[stack subarrayWithRange:NSMakeRange(0, limit)] componentsJoinedByString:@"\n"]);
                    }
                    if (completion) completion();
                    return;
                }
            }

            // Strip iOS 27 detent glass rectangle BEFORE presentViewController: for CreateMenu
            // (CreateMenu child VC mounts lazily after viewDidLoad, so also match taps from the bottom TabBar!)
            // Meanwhile taps on Mini Player's Speaker icon (y < winH - 94) are NOT matched, keeping Connect Device Picker native!
            BOOL tappedBottomTab = (gLastTouchInCreateTabZone && (CACurrentMediaTime() - gLastTouchBeganTime) < 0.85);
            if (isSpotifySheet && (SLGVCContainsCreateMenu(vcToPresent) || tappedBottomTab)) {
                SLGClearSheetDetentGlassBackground(vcToPresent);
            }

            if (origIMP) {
                ((void (*)(id, SEL, id, BOOL, id))origIMP)(selfObj, presSel, vcToPresent, flag, completion);
            }

            if (logCount < 15 && !SLGShouldSkipSheetClassName(vcClsName)) {
                logCount++;
                SLGLog(@"Presented Modal: vc=%@ presCtrl=%@ style=%ld",
                       vcClsName,
                       NSStringFromClass(vcToPresent.presentationController.class),
                       (long)vcToPresent.modalPresentationStyle);
            }

            // Only hook dedicated short sheet/menu VC classes — NEVER generic page hosts like MusicAppPageHostingViewController!
            BOOL isDedicatedSheetVC = (isSpotifySheet ||
                                       [vcClsName.lowercaseString containsString:@"bottomsheet"] ||
                                       [vcClsName.lowercaseString containsString:@"contextmenu"] ||
                                       [vcClsName.lowercaseString containsString:@"actionsheet"]);
            if (isDedicatedSheetVC && !SLGShouldSkipSheetClassName(vcClsName)) {
                SLGSwizzleVoidNoArg(vcToPresent.class, @selector(viewDidLayoutSubviews), ^(id layoutVC) {
                    SLGInspectAndStylePresentedSheetVC((UIViewController *)layoutVC);
                });

                __weak UIViewController *weakVC = vcToPresent;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (weakVC) SLGInspectAndStylePresentedSheetVC(weakVC);
                });
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (weakVC) SLGInspectAndStylePresentedSheetVC(weakVC);
                });
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (weakVC) SLGInspectAndStylePresentedSheetVC(weakVC);
                });
            }
            // Whenever ANY modal opens (Create menu, full-screen player, create playlist page), smoothly restore dock to expanded!
            if (gDockCollapsed) {
                SLGSetDockCollapsed(NO, YES);
            }
        });

        if (!class_addMethod(UIViewController.class, presSel, newIMP, types)) {
            origIMP = method_setImplementation(m, newIMP);
        }
    });
}

static BOOL SLGIsSubclassOf(Class cls, Class targetSuper) {
    if (!cls || !targetSuper) return NO;
    Class cur = cls;
    int guard = 0;
    while (cur && guard++ < 32) {
        if (cur == targetSuper) return YES;
        cur = class_getSuperclass(cur);
    }
    return NO;
}

static void SLGReapplyActiveMiniPlayerFromDescendant(UIView *v) {
    if (!v || !v.window) return;
    for (UIView *cur = v; cur; cur = cur.superview) {
        if (objc_getAssociatedObject(cur, &kSLGNPGlassAttachedKey)) {
            SLGStyleNowPlayingBar(cur);
            return;
        }
    }
    if (gActiveNowPlayingHost && gActiveNowPlayingHost.window) {
        SLGStyleNowPlayingBar(gActiveNowPlayingHost);
    }
}

static void SLGDiscoverAndHookSpotifyClasses(void) {
    SLGInstallAntiRevertBackgroundShield();
    SLGInstallAdaptiveThemeHooks();
    SLGInstallSheetPresentationHook();
    SLGInstallScrollCollapseHook();

    SLGSwizzleVoidNoArg(UIWindow.class, @selector(makeKeyAndVisible), ^(id selfObj) {
        UIWindow *win = (UIWindow *)selfObj;
        // Leave UIWindow unspecified so iOS system Light/Dark changes propagate live!
        if (win.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            win.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        }
        SLGSyncSystemThemeIfChanged(NO);
    });
    SLGSwizzleVoidOneObjArg(UIWindow.class, @selector(setRootViewController:), ^(id selfObj, id vc) {
        UIWindow *win = (UIWindow *)selfObj;
        if (win.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            win.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        }
    });
    SLGSwizzleVoidNoArg(UITabBar.class, @selector(layoutSubviews), ^(id selfObj) {
        SLGStyleUITabBar((UITabBar *)selfObj);
    });
    SLGSwizzleVoidOneObjArg(UITabBar.class, @selector(setSelectedItem:), ^(id selfObj, id item) {
        if (gDockCollapsed) {
            SLGSetDockCollapsed(NO, YES);
        }
        SLGStyleUITabBar((UITabBar *)selfObj);
    });

    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    if (!classes || count == 0) return;

    Class uiViewCls = UIView.class;
    Class uiVCCls = UIViewController.class;
    NSMutableArray<NSString *> *discoveredSheets = [NSMutableArray array];

    for (unsigned int i = 0; i < count; i++) {
        Class cls = classes[i];
        const char *rawName = class_getName(cls);
        if (!rawName) continue;

        BOOL maybeTab = (strstr(rawName, "TabBar") != NULL);
        BOOL maybeNP = (strstr(rawName, "NowPlayingBar") != NULL ||
                        strstr(rawName, "NowPlaying_BarImpl") != NULL ||
                        strstr(rawName, "SliderNowPlaying") != NULL);
        BOOL maybeHeader = (strstr(rawName, "HomeHeader") != NULL ||
                            strstr(rawName, "FilterBar") != NULL ||
                            strstr(rawName, "GradientView") != NULL);
        BOOL maybeSheet = (strstr(rawName, "BottomSheet") != NULL ||
                           strstr(rawName, "CreateMenu") != NULL ||
                           strstr(rawName, "CreateSheet") != NULL ||
                           strstr(rawName, "CreationMenu") != NULL ||
                           strstr(rawName, "ActionSheet") != NULL ||
                           strstr(rawName, "ContextMenu") != NULL);

        if (!maybeTab && !maybeNP && !maybeHeader && !maybeSheet) continue;

        NSString *name = @(rawName);
        if ([name hasPrefix:@"UI"] || [name hasPrefix:@"_UI"] ||
            [name hasPrefix:@"NS"] || [name hasPrefix:@"_NS"] ||
            [name hasPrefix:@"..NSKVO"] || [name hasPrefix:@"NSKVONotifying"]) {
            continue;
        }

        if (maybeTab && SLGIsSubclassOf(cls, uiViewCls)) {
            if ([name isEqualToString:@"SPTAdaptiveTabBarBackgroundContainer"]) {
                SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                    UIView *v = (UIView *)selfObj;
                    if ([v.superview isKindOfClass:UITabBar.class]) {
                        UITabBar *tb = (UITabBar *)v.superview;
                        if (SLGTabBarHasNativeLiquidGlass(tb)) {
                            v.alpha = 0.0;
                            for (UIView *child in v.subviews) {
                                child.alpha = 0.0;
                            }
                        }
                        SLGStyleUITabBar(tb);
                        return;
                    }
                    SLGForEachView(v, ^(UIView *sub, BOOL *stop) {
                        if ([sub isKindOfClass:UITabBar.class]) {
                            SLGStyleUITabBar((UITabBar *)sub);
                        }
                    });
                });
            } else if ([name hasSuffix:@"TabBarView"] ||
                       [name containsString:@"TabBarCompactView"] ||
                       [name containsString:@"TabBarRegularView"] ||
                       [name containsString:@"TabBarSidebarView"]) {
                SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                    SLGStyleCustomTabBar((UIView *)selfObj);
                });
            }
        }

        if (maybeNP) {
            if (SLGIsSubclassOf(cls, uiVCCls) &&
                ([name containsString:@"NowPlayingBarViewController"] ||
                 [name containsString:@"NowPlayingBarContainerViewController"])) {
                SLGSwizzleVoidNoArg(cls, @selector(viewDidLayoutSubviews), ^(id selfObj) {
                    UIViewController *vc = (UIViewController *)selfObj;
                    if (vc.isViewLoaded) SLGStyleNowPlayingBar(vc.view);
                });
            } else if (SLGIsSubclassOf(cls, uiViewCls)) {
                if ([name hasSuffix:@"NowPlayingBarView"] || [name hasSuffix:@"NowPlayingBarTopStack"]) {
                    SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                        SLGStyleNowPlayingBar((UIView *)selfObj);
                    });
                } else if ([name containsString:@"InformationCollectionView"] ||
                           [name containsString:@"InformationCell"]) {
                    // Swipe-to-skip track hook: immediately re-strip any newly created cells & track backgrounds!
                    SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                        SLGReapplyActiveMiniPlayerFromDescendant((UIView *)selfObj);
                    });
                } else if ([name containsString:@"SliderNowPlaying"]) {
                    // Keep mini player progress slider permanently hidden across track switches (full-screen slider is taller and untouched)
                    SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                        UIView *slider = (UIView *)selfObj;
                        if (slider.bounds.size.height > 0 && slider.bounds.size.height <= 8.0) {
                            slider.alpha = 0.0;
                        }
                    });
                }
            }
        }

        if (maybeHeader && SLGIsSubclassOf(cls, uiViewCls)) {
            if ([name containsString:@"HomeHeaderView"] || [name containsString:@"FilterBarView"]) {
                SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                    SLGStyleHeaderOrBar((UIView *)selfObj);
                });
            } else if ([name containsString:@"GradientView"]) {
                SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                    UIView *gv = (UIView *)selfObj;
                    if (!gv.window || SLGIsInsideOwnView(gv)) return;
                    BOOL prev = gSLGThemeApplying;
                    gSLGThemeApplying = YES;
                    if ([gv.layer isKindOfClass:CAGradientLayer.class]) {
                        SLGApplyThemeToGradientLayer((CAGradientLayer *)gv.layer, gv);
                    }
                    for (CALayer *sl in gv.layer.sublayers) {
                        if ([sl isKindOfClass:CAGradientLayer.class]) {
                            SLGApplyThemeToGradientLayer((CAGradientLayer *)sl, gv);
                        }
                    }
                    gSLGThemeApplying = prev;
                });
            }
        }

        if (maybeSheet && !SLGShouldSkipSheetClassName(name)) {
            if (discoveredSheets.count < 20) {
                [discoveredSheets addObject:name];
            }
            if (SLGIsSubclassOf(cls, uiVCCls)) {
                SLGSwizzleVoidNoArg(cls, @selector(viewDidLayoutSubviews), ^(id selfObj) {
                    SLGInspectAndStylePresentedSheetVC((UIViewController *)selfObj);
                });
            } else if (SLGIsSubclassOf(cls, uiViewCls)) {
                if ([name containsString:@"CreateMenuScrollView"]) {
                    SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                        UIView *v = (UIView *)selfObj;
                        if (v.window && v.bounds.size.height >= 80.0) {
                            v.layer.cornerRadius = 26.0;
                            v.layer.cornerCurve = kCACornerCurveContinuous;
                            // Also locate owning VC to strip UIDropShadowView glass rectangle after full expansion
                            UIResponder *resp = v.nextResponder;
                            while (resp && ![resp isKindOfClass:UIViewController.class]) {
                                resp = resp.nextResponder;
                            }
                            if ([resp isKindOfClass:UIViewController.class]) {
                                SLGStripDropShadowBackdropForCreateMenu((UIViewController *)resp, v, v.window);
                            }
                            SLGApplySingleLiquidGlassToSheetCard(v, v.superview.superview, 26.0);
                        }
                    });
                } else if ([name containsString:@"CreateMenuView"]) {
                    // Outer wrapper base must stay completely transparent (NO double container!)
                    SLGSwizzleVoidNoArg(cls, @selector(layoutSubviews), ^(id selfObj) {
                        UIView *v = (UIView *)selfObj;
                        v.backgroundColor = UIColor.clearColor;
                        v.layer.backgroundColor = NULL;
                        v.layer.shadowOpacity = 0.0f;
                        SLGProtectClearBackground(v);
                    });
                }
            }
        }
    }

    free(classes);

    static dispatch_once_t sheetLogOnce;
    dispatch_once(&sheetLogOnce, ^{
        if (discoveredSheets.count > 0) {
            SLGLog(@"Discovered Sheet/Menu classes (%lu): %@",
                   (unsigned long)discoveredSheets.count,
                   [discoveredSheets componentsJoinedByString:@", "]);
        }
    });
}

static void SLGApplyToExistingWindows(void) {
    gIsLightTheme = (SLGCurrentSystemInterfaceStyle() == UIUserInterfaceStyleLight);
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            w.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
            SLGForEachView(w, ^(UIView *v, BOOL *stop) {
                if ([v isKindOfClass:UITabBar.class]) {
                    SLGStyleUITabBar((UITabBar *)v);
                    return;
                }
                if (gIsLightTheme) {
                    SLGApplyThemeToSingleView(v);
                }
                NSString *cls = NSStringFromClass(v.class);
                if ([cls hasSuffix:@"TabBarView"] || [cls containsString:@"TabBarSidebarView"]) {
                    SLGStyleCustomTabBar(v);
                } else if ([cls hasSuffix:@"NowPlayingBarView"] || [cls hasSuffix:@"NowPlayingBarTopStack"]) {
                    SLGStyleNowPlayingBar(v);
                } else if ([cls containsString:@"HomeHeaderView"] || [cls containsString:@"FilterBarView"]) {
                    SLGStyleHeaderOrBar(v);
                }
            });
            if (w.rootViewController) {
                SLGUpdateStatusBarRecursive(w.rootViewController);
            }

            NSMutableArray<UIViewController *> *vcQueue = [NSMutableArray array];
            if (w.rootViewController) [vcQueue addObject:w.rootViewController];
            while (vcQueue.count > 0) {
                UIViewController *vc = vcQueue.firstObject;
                [vcQueue removeObjectAtIndex:0];
                NSString *vcName = NSStringFromClass(vc.class);
                if (([vcName containsString:@"NowPlayingBarViewController"] ||
                     [vcName containsString:@"NowPlayingBarContainerViewController"]) && vc.isViewLoaded) {
                    SLGStyleNowPlayingBar(vc.view);
                }
                if (vc.presentedViewController) [vcQueue addObject:vc.presentedViewController];
                for (UIViewController *child in vc.childViewControllers) {
                    [vcQueue addObject:child];
                }
            }
        }
    }
}

static BOOL SLGIsRunningInSpotify(void) {
    NSBundle *mainBundle = NSBundle.mainBundle;
    NSString *bundleID = (mainBundle.bundleIdentifier ?: @"").lowercaseString;
    NSString *bundlePath = (mainBundle.bundlePath ?: @"").lowercaseString;
    NSString *execName = ((NSString *)[mainBundle objectForInfoDictionaryKey:@"CFBundleExecutable"] ?: @"").lowercaseString;

    if ([bundleID containsString:@"spotify"] ||
        [bundlePath containsString:@"spotify"] ||
        [execName isEqualToString:@"spotify"]) {
        return YES;
    }
    if (NSClassFromString(@"SPTURL") != Nil ||
        NSClassFromString(@"SPTAdaptiveTabBarBackgroundContainer") != Nil ||
        NSClassFromString(@"_TtC23NavigationUI_TabBarImpl10TabBarView") != Nil ||
        NSClassFromString(@"SPTEncoreLabel") != Nil) {
        return YES;
    }
    SEL guestSel = NSSelectorFromString(@"guestAppInfo");
    if ([NSUserDefaults respondsToSelector:guestSel]) {
        NSDictionary *info = ((id (*)(id, SEL))objc_msgSend)(NSUserDefaults.class, guestSel);
        if ([info.description.lowercaseString containsString:@"spotify"]) return YES;
    }
    return NO;
}

#pragma mark - iOS 26/27 SDK Compatibility Crash Shield

static char kSLGSerializedQueueKey;

static BOOL SLGIsSPTDataLoaderQueue(NSOperationQueue *q) {
    if (!q) return NO;
    if ([objc_getAssociatedObject(q, &kSLGSerializedQueueKey) boolValue]) return YES;
    NSString *qName = q.name;
    if (qName && ([qName containsString:@"SPTDataLoader"] || [qName containsString:@"DataLoaderService"])) return YES;
    dispatch_queue_t uq = q.underlyingQueue;
    if (uq) {
        const char *lbl = dispatch_queue_get_label(uq);
        if (lbl && (strstr(lbl, "SPTDataLoader") != NULL || strstr(lbl, "DataLoaderService") != NULL)) return YES;
    }
    return NO;
}

static void SLGInstallEeveeConcurrencyShield(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // EeveeSpotify hooks SPTDataLoaderService's NSURLSessionDataDelegate callbacks and mutates an unlocked Swift Dictionary.
        // When opening the Profile Sidebar, Spotify fires parallel user/plan/updates requests on SPTDataLoaderService's concurrent
        // NSOperationQueue, causing frequent SIGSEGV crashes in swift_isUniquelyReferenced_nonNull_native!
        // Serializing SPTDataLoader's NSOperationQueue (maxConcurrentOperationCount = 1) eliminates the race condition cleanly with ZERO locks!

        // 1. NSOperationQueue.setMaxConcurrentOperationCount:
        {
            SEL sel = @selector(setMaxConcurrentOperationCount:);
            Method m = class_getInstanceMethod(NSOperationQueue.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(NSOperationQueue *selfObj, NSInteger cnt) {
                    if (cnt != 1 && SLGIsSPTDataLoaderQueue(selfObj)) {
                        static int logCnt = 0;
                        if (logCnt++ < 5) {
                            SLGLog(@"EeveeConcurrencyShield: clamped SPTDataLoader maxConcurrent %ld -> 1", (long)cnt);
                        }
                        cnt = 1;
                    }
                    if (orig) ((void (*)(id, SEL, NSInteger))orig)(selfObj, sel, cnt);
                });
                if (!class_addMethod(NSOperationQueue.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 2. NSOperationQueue.setName:
        {
            SEL sel = @selector(setName:);
            Method m = class_getInstanceMethod(NSOperationQueue.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(NSOperationQueue *selfObj, NSString *name) {
                    if (orig) ((void (*)(id, SEL, NSString *))orig)(selfObj, sel, name);
                    if (name && ([name containsString:@"SPTDataLoader"] || [name containsString:@"DataLoaderService"])) {
                        objc_setAssociatedObject(selfObj, &kSLGSerializedQueueKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        if (selfObj.maxConcurrentOperationCount != 1) {
                            NSInteger prev = selfObj.maxConcurrentOperationCount;
                            selfObj.maxConcurrentOperationCount = 1;
                            static int logCnt = 0;
                            if (logCnt++ < 5) {
                                SLGLog(@"EeveeConcurrencyShield: serialized named queue %@ (prevMax=%ld -> 1)", name, (long)prev);
                            }
                        }
                    }
                });
                if (!class_addMethod(NSOperationQueue.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 3. NSOperationQueue.setUnderlyingQueue: (Catch queues named via GCD dispatch_queue_create label!)
        {
            SEL sel = @selector(setUnderlyingQueue:);
            Method m = class_getInstanceMethod(NSOperationQueue.class, sel);
            if (m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^(NSOperationQueue *selfObj, dispatch_queue_t uq) {
                    if (orig) ((void (*)(id, SEL, dispatch_queue_t))orig)(selfObj, sel, uq);
                    if (uq) {
                        const char *lbl = dispatch_queue_get_label(uq);
                        if (lbl && (strstr(lbl, "SPTDataLoader") != NULL || strstr(lbl, "DataLoaderService") != NULL)) {
                            objc_setAssociatedObject(selfObj, &kSLGSerializedQueueKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            if (selfObj.maxConcurrentOperationCount != 1) {
                                NSInteger prev = selfObj.maxConcurrentOperationCount;
                                selfObj.maxConcurrentOperationCount = 1;
                                static int logCnt = 0;
                                if (logCnt++ < 5) {
                                    SLGLog(@"EeveeConcurrencyShield: serialized underlying GCD queue %s (prevMax=%ld -> 1)", lbl, (long)prev);
                                }
                            }
                        }
                    }
                });
                if (!class_addMethod(NSOperationQueue.class, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }

        // 4. +[NSURLSession sessionWithConfiguration:delegate:delegateQueue:]
        {
            Class metaCls = object_getClass((id)NSURLSession.class);
            SEL sel = @selector(sessionWithConfiguration:delegate:delegateQueue:);
            Method m = class_getClassMethod(NSURLSession.class, sel);
            if (metaCls && m) {
                const char *types = method_getTypeEncoding(m);
                __block IMP orig = method_getImplementation(m);
                IMP imp = imp_implementationWithBlock(^NSURLSession *(id selfCls, NSURLSessionConfiguration *cfg, id delegate, NSOperationQueue *queue) {
                    if (delegate && queue) {
                        const char *delCls = class_getName([delegate class]);
                        BOOL matchDel = (delCls && (strstr(delCls, "SPTDataLoader") != NULL || strstr(delCls, "DataLoader") != NULL));
                        if (matchDel || SLGIsSPTDataLoaderQueue(queue)) {
                            objc_setAssociatedObject(queue, &kSLGSerializedQueueKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            if (queue.maxConcurrentOperationCount != 1) {
                                NSInteger prev = queue.maxConcurrentOperationCount;
                                queue.maxConcurrentOperationCount = 1;
                                static int logCnt = 0;
                                if (logCnt++ < 5) {
                                    SLGLog(@"EeveeConcurrencyShield: serialized NSURLSession delegate=%s (prevMax=%ld -> 1)",
                                           delCls ?: "?", (long)prev);
                                }
                            }
                        }
                    }
                    return orig ? ((NSURLSession *(*)(id, SEL, id, id, id))orig)(selfCls, sel, cfg, delegate, queue) : nil;
                });
                if (!class_addMethod(metaCls, sel, imp, types)) orig = method_setImplementation(m, imp);
            }
        }
    });
}

static void SLGInstallSDK26CompatShield(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SLGInstallEeveeConcurrencyShield();

        Class fmCls = NSFileManager.class;
        SEL setDelSel = @selector(setDelegate:);
        Method m = class_getInstanceMethod(fmCls, setDelSel);
        if (m) {
            const char *types = method_getTypeEncoding(m);
            __block IMP origIMP = method_getImplementation(m);
            IMP safeIMP = imp_implementationWithBlock(^(id selfObj, id delegate) {
                if (selfObj == NSFileManager.defaultManager) {
                    return;
                }
                if (origIMP) {
                    ((void (*)(id, SEL, id))origIMP)(selfObj, setDelSel, delegate);
                }
            });
            if (!class_addMethod(fmCls, setDelSel, safeIMP, types)) {
                origIMP = method_setImplementation(m, safeIMP);
            }
        }
    });
}

#pragma mark - Entry Point

__attribute__((constructor))
static void SLGInitialize(void) {
    @autoreleasepool {
        SLGInstallSDK26CompatShield();

        if (!SLGIsRunningInSpotify()) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (SLGIsRunningInSpotify()) {
                    gIsLightTheme = (SLGCurrentSystemInterfaceStyle() == UIUserInterfaceStyleLight);
                    SLGLog(@"SpotifyLiquidGlass v1.0.0 late-activated | LiquidGlassAPI=%@ | SystemStyle=%ld (%@)",
                           SLGSupportsLiquidGlass() ? @"YES" : @"NO",
                           (long)SLGCurrentSystemInterfaceStyle(),
                           gIsLightTheme ? @"LIGHT" : @"DARK");
                    SLGDiscoverAndHookSpotifyClasses();
                    SLGApplyToExistingWindows();
                }
            });
            return;
        }

        gIsLightTheme = (SLGCurrentSystemInterfaceStyle() == UIUserInterfaceStyleLight);
        SLGLog(@"SpotifyLiquidGlass v1.0.0 loaded | Device=%@ OS=%@ | LiquidGlassAPI=%@ | SystemStyle=%ld (%@)",
               UIDevice.currentDevice.model, UIDevice.currentDevice.systemVersion,
               SLGSupportsLiquidGlass() ? @"YES" : @"NO",
               (long)SLGCurrentSystemInterfaceStyle(),
               gIsLightTheme ? @"LIGHT" : @"DARK");

        SLGDiscoverAndHookSpotifyClasses();

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *note) {
            SLGDiscoverAndHookSpotifyClasses();
            SLGApplyToExistingWindows();
        }];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SLGDiscoverAndHookSpotifyClasses();
            SLGApplyToExistingWindows();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SLGApplyToExistingWindows();
        });
    }
}
