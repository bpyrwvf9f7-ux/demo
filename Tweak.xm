// ============================================================================
// 真灵动岛 (ZhenLingDongIsland) — SpringBoard 注入插件
// 目标: iPhone 14 Pro Max / iOS 16.1.1 / Dopamine rootless
//
// 流程:
//   1. 动态 hook 通知展示入口(按方法特征匹配, 不依赖固定方法名)
//   2. 仅处理「设置中勾选过的应用」, 提取标题 / 正文 / bundleID
//   3. 交给系统灵动岛(Aperture)元素注册层; 注册失败回退系统原横幅
//   4. 诊断日志与私有接口探测写入 /var/mobile/Library/Logs/ZhenLingDongIsland/
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <CoreFoundation/CoreFoundation.h>
#import "ZLDIslandAperture.h"

static NSString *const kZLDPath = @"/var/mobile/Library/Preferences/com.zhenlingdongisland.plist";
static NSString *const kZLDLogDir = @"/var/mobile/Library/Logs/ZhenLingDongIsland";
static NSString *const kZLDLogFile = @"/var/mobile/Library/Logs/ZhenLingDongIsland/zld.log";
static NSString *const kZLDApiFile = @"/var/mobile/Library/Logs/ZhenLingDongIsland/api.txt";
static const char *const kZLDChangedNotification = "com.zhenlingdongisland/ReloadPrefs";

#pragma mark - 诊断日志

@interface ZLDLogger : NSObject
+ (void)setup;
+ (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
@end

@implementation ZLDLogger

+ (void)setup {
    [[NSFileManager defaultManager] createDirectoryAtPath:kZLDLogDir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:NULL];
}

+ (void)writeText:(NSString *)text {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kZLDLogDir withIntermediateDirectories:YES attributes:nil error:NULL];

    NSDictionary *attrs = [fm attributesOfItemAtPath:kZLDLogFile error:NULL];
    if (attrs && [attrs fileSize] > 400 * 1024) {
        [fm removeItemAtPath:kZLDLogFile error:NULL];
    }
    if (![fm fileExistsAtPath:kZLDLogFile]) {
        [fm createFileAtPath:kZLDLogFile contents:nil attributes:nil];
    }

    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:kZLDLogFile];
    if (!handle) return;
    @try {
        [handle seekToEndOfFile];
        [handle writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (NSException *exception) {
    } @finally {
        [handle closeFile];
    }
}

+ (void)log:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [self writeText:[NSString stringWithFormat:@"[%@] %@\n", [NSDate date], message]];
}

@end

#pragma mark - 设置读取

@interface ZLDConfig : NSObject
+ (NSDictionary *)prefs;
+ (void)reload;
+ (BOOL)enabled;
+ (NSInteger)style;
+ (NSInteger)tapAction;
+ (NSInteger)pullAction;
+ (BOOL)disableLandscape;
+ (BOOL)hideAfterScroll;
+ (double)scrollSpeed;
+ (double)dwellDuration;
+ (BOOL)closeOnBackground;
+ (BOOL)shouldSuppressBanner;
+ (BOOL)isAppSelected:(NSString *)bundleID;
@end

@implementation ZLDConfig

+ (NSDictionary *)prefs {
    return [NSDictionary dictionaryWithContentsOfFile:kZLDPath] ?: @{};
}

+ (void)reload {
}

+ (BOOL)enabled {
    id v = [self.prefs objectForKey:@"enabled"];
    return v ? [v boolValue] : YES;
}

+ (NSInteger)style {
    id v = [self.prefs objectForKey:@"style"];
    return v ? [v integerValue] : 2;
}

+ (NSInteger)tapAction {
    id v = [self.prefs objectForKey:@"tapAction"];
    return v ? [v integerValue] : 0;
}

+ (NSInteger)pullAction {
    id v = [self.prefs objectForKey:@"pullAction"];
    return v ? [v integerValue] : 1;
}

+ (BOOL)disableLandscape {
    id v = [self.prefs objectForKey:@"disableLandscape"];
    return v ? [v boolValue] : YES;
}

+ (BOOL)hideAfterScroll {
    id v = [self.prefs objectForKey:@"hideAfterScroll"];
    return v ? [v boolValue] : YES;
}

+ (double)scrollSpeed {
    id v = [self.prefs objectForKey:@"scrollSpeed"];
    return v ? [v doubleValue] : 8.0;
}

+ (double)dwellDuration {
    id v = [self.prefs objectForKey:@"dwellDuration"];
    return v ? [v doubleValue] : 6.0;
}

+ (BOOL)closeOnBackground {
    id v = [self.prefs objectForKey:@"closeOnBackground"];
    return v ? [v boolValue] : NO;
}

+ (BOOL)shouldSuppressBanner {
    id v = [self.prefs objectForKey:@"suppressBanner"];
    return v ? [v boolValue] : NO;
}

+ (BOOL)isAppSelected:(NSString *)bundleID {
    if (bundleID.length == 0) return NO;
    id apps = [self.prefs objectForKey:@"selectedApps"];
    return [apps isKindOfClass:[NSArray class]] ? [apps containsObject:bundleID] : NO;
}

@end

#pragma mark - 取值工具(多候选 selector, 运行时解析)

static id ZLDObjectValue(id object, NSArray<NSString *> *selectors) {
    if (!object) return nil;
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if ([object respondsToSelector:selector]) {
            @try {
                return ((id (*)(id, SEL))objc_msgSend)(object, selector);
            } @catch (NSException *exception) {
                continue;
            }
        }
    }
    return nil;
}

static NSString *ZLDStringFromObject(id object, NSArray<NSString *> *selectors) {
    id value = ZLDObjectValue(object, selectors);
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)value string];
    return nil;
}

// 去掉零宽/占位/不可见字符, 清洗后无内容则返回 nil
static NSString *ZLDVisibleText(NSString *s) {
    if (!s) return nil;
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == 0x200B || c == 0x200C || c == 0x200D || c == 0xFEFF ||
            c == 0x00A0 || c == 0x3164 || c == 0x3163) continue;
        [out appendFormat:@"%C", c];
    }
    NSString *r = [out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return r.length ? r : nil;
}

#pragma mark - 应用信息

static NSString *ZLDAppName(NSString *bundleID) {
    if (!bundleID) return @"通知";
    NSString *n = nil;
    @try {
        Class ls = NSClassFromString(@"LSApplicationProxy");
        SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (ls && [ls respondsToSelector:sel]) {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)(ls, sel, bundleID);
            n = [proxy valueForKey:@"localizedName"];
        }
    } @catch (__unused NSException *e) {}
    return n.length ? n : bundleID;
}

static UIImage *ZLDAppIcon(NSString *bundleID) {
    if (!bundleID) return nil;
    @try {
        Class ls = NSClassFromString(@"LSApplicationProxy");
        SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (ls && [ls respondsToSelector:sel]) {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)(ls, sel, bundleID);
            id icon = [proxy valueForKey:@"icon"];
            if ([icon isKindOfClass:[UIImage class]]) return icon;
            if (icon) {
                id img = [icon valueForKey:@"image"];
                if ([img isKindOfClass:[UIImage class]]) return img;
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static void ZLDOpenApp(NSString *bundleID) {
    if (bundleID.length == 0) return;
    @try {
        id ws = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"LSApplicationWorkspace"),
                                               NSSelectorFromString(@"defaultWorkspace"));
        SEL sel = NSSelectorFromString(@"openApplicationWithBundleID:");
        if ([ws respondsToSelector:sel]) {
            ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, sel, bundleID);
            [ZLDLogger log:@"[tap] 打开 %@", bundleID];
        }
    } @catch (__unused NSException *e) {}
}

#pragma mark - 上岛展示

@interface ZLDIslandPresenter : NSObject
+ (void)presentTitle:(NSString *)title message:(NSString *)message bundleID:(NSString *)bundleID;
+ (void)probeAPI;
@end

@implementation ZLDIslandPresenter

+ (void)presentTitle:(NSString *)title message:(NSString *)message bundleID:(NSString *)bundleID {
    NSString *appName = ZLDAppName(bundleID);
    UIImage *icon = ZLDAppIcon(bundleID);
    BOOL ok = ZLDAperturePresent(title ?: @"", message ?: @"", bundleID, appName, icon);
    if (!ok) {
        [ZLDLogger log:@"[present] 系统岛注册未成功, 本次回退横幅 | bid=%@", bundleID];
    } else {
        [ZLDLogger log:@"[present] 已提交系统岛 | bid=%@", bundleID];
    }
}

+ (void)probeAPI {
    @autoreleasepool {
        NSMutableString *output = [NSMutableString string];
        [output appendFormat:@"# ZhenLingDongIsland API probe\n# date: %@\n# device: %@ / iOS %@\n\n",
            [NSDate date],
            [[UIDevice currentDevice] model],
            [[UIDevice currentDevice] systemVersion]];

        // 候选系统岛管理器/控制器类是否存在
        NSArray *candidateClasses = @[
            @"SAUISystemApertureManager", @"SAUISystemApertureElementSourceManager",
            @"SBSystemApertureController", @"SBSystemApertureViewController",
            @"SAUIElementViewController", @"SAUISystemApertureElementSource",
            @"SAUISystemApertureElementObserver", @"SAUIElementViewProvider"
        ];
        for (NSString *name in candidateClasses) {
            Class c = NSClassFromString(name);
            [output appendFormat:@"[class] %@ -> %@\n", name, c ? @"存在" : @"不存在"];
            if (!c) continue;
            unsigned int n = 0;
            Method *im = class_copyMethodList(c, &n);
            [output appendString:@"  - "];
            for (unsigned int i = 0; i < n; i++) {
                [output appendFormat:@"%@ ", NSStringFromSelector(method_getName(im[i]))];
            }
            free(im);
            [output appendString:@"\n"];
        }

        // 全量类扫描: 关键字覆盖 island / aperture / burger / breadcrumb / pill / saui
        NSArray *keywords = @[@"island", @"aperture", @"burger", @"breadcrumb", @"pill", @"saui"];
        int classCount = objc_getClassList(NULL, 0);
        if (classCount > 0) {
            Class *classes = (Class *)malloc(sizeof(Class) * classCount);
            if (classes) {
                classCount = objc_getClassList(classes, classCount);
                NSMutableArray<NSString *> *names = [NSMutableArray array];
                for (int i = 0; i < classCount; i++) {
                    NSString *name = NSStringFromClass(classes[i]);
                    NSString *lower = name.lowercaseString;
                    for (NSString *kw in keywords) {
                        if ([lower containsString:kw]) { [names addObject:name]; break; }
                    }
                }
                free(classes);

                [names sortUsingSelector:@selector(compare:)];
                for (NSString *name in names) {
                    Class cls = NSClassFromString(name);
                    [output appendFormat:@"\nclass %@\n", name];
                    unsigned int methodCount = 0;
                    Method *methods = class_copyMethodList(cls, &methodCount);
                    for (unsigned int i = 0; i < methodCount; i++) {
                        [output appendFormat:@"  - %s\n", sel_getName(method_getName(methods[i]))];
                    }
                    if (methods) free(methods);
                }
            }
        }

        [output appendString:ZLDApertureProbeText()];

        NSError *error = nil;
        [output writeToFile:kZLDApiFile atomically:YES encoding:NSUTF8StringEncoding error:&error];
        [ZLDLogger log:@"API 探测写入 %@ (%@)", kZLDApiFile, error ? error.localizedDescription : @"成功"];
    }
}

@end

#pragma mark - 通知解析与分发

@interface ZLDNotificationBridge : NSObject
@end

@implementation ZLDNotificationBridge

+ (void)handleRequest:(id)request {
    @autoreleasepool {
        if (![ZLDConfig enabled] || !request) return;

        id content = ZLDObjectValue(request, @[@"content"]);
        NSString *title = ZLDVisibleText(ZLDStringFromObject(content, @[@"title", @"header"]));
        NSString *message = ZLDVisibleText(ZLDStringFromObject(content, @[@"message", @"body"]));
        if (message.length == 0) message = ZLDVisibleText(ZLDStringFromObject(content, @[@"subtitle"]));
        if (message.length == 0) { message = title; title = nil; }
        if (message.length == 0) return;
        if (title.length == 0) title = @"新通知";

        NSString *bundleID = ZLDVisibleText(ZLDStringFromObject(request,
            @[@"bundleIdentifier", @"sectionIdentifier",
              @"topIconBundleIdentifier", @"applicationBundleIdentifier"]));
        if (bundleID.length == 0) bundleID = ZLDVisibleText(ZLDStringFromObject(content, @[@"bundleIdentifier"]));
        if (bundleID.length == 0) {
            [ZLDLogger log:@"未取到 bundleID, 跳过该通知"];
            return;
        }

        if (![ZLDConfig isAppSelected:bundleID]) {
            [ZLDLogger log:@"应用未勾选, 跳过 %@", bundleID];
            return;
        }

        static NSString *lastKey = nil;
        static CFAbsoluteTime lastTime = 0;
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@", bundleID, title, message];
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (lastKey && [lastKey isEqualToString:key] && now - lastTime < 1.5) return;
        lastKey = key;
        lastTime = now;

        [ZLDLogger log:@"命中通知 %@ | %@ | %@", bundleID, title, message];
        [ZLDIslandPresenter presentTitle:title message:message bundleID:bundleID];
    }
}

@end

#pragma mark - 动态 hook 安装

static NSMutableDictionary<NSString *, NSValue *> *gOriginalIMPs = nil;

static BOOL ZLDLooksLikeNotificationPresenter(NSString *selectorName) {
    if ([selectorName rangeOfString:@"Request"].location == NSNotFound) return NO;
    NSArray<NSString *> *prefixes = @[@"present", @"post", @"show", @"insert",
                                       @"display", @"_present", @"_post"];
    for (NSString *prefix in prefixes) {
        if ([selectorName hasPrefix:prefix]) return YES;
    }
    return NO;
}

static void ZLDInstallNotificationHooks(void) {
    gOriginalIMPs = [NSMutableDictionary dictionary];

    NSArray<NSString *> *classNames = @[
        @"SBNotificationBannerDestination",
        @"SBBannerManager",
        @"SBNotificationCenterController",
        @"NCNotificationDispatcher",
        @"SBUserNotificationAlert",
        @"SBUserNotificationManager"
    ];

    for (NSString *className in classNames) {
        Class cls = objc_getClass(className.UTF8String);
        if (!cls) {
            [ZLDLogger log:@"未找到类 %@, 跳过", className];
            continue;
        }

        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(cls, &methodCount);
        if (!methods) continue;

        for (unsigned int i = 0; i < methodCount; i++) {
            SEL selector = method_getName(methods[i]);
            NSString *selectorName = NSStringFromSelector(selector);

            if (!ZLDLooksLikeNotificationPresenter(selectorName)) continue;
            if (method_getNumberOfArguments(methods[i]) != 3) continue;

            const char *returnType = method_copyReturnType(methods[i]);
            BOOL returnsVoid = (returnType && returnType[0] == 'v');
            if (returnType) free((void *)returnType);
            if (!returnsVoid) continue;

            NSString *key = [className stringByAppendingFormat:@".%@", selectorName];
            if (gOriginalIMPs[key]) continue;

            IMP original = method_getImplementation(methods[i]);
            gOriginalIMPs[key] = [NSValue valueWithPointer:(void *)original];

            id block = ^(id target, id argument) {
                @try {
                    [ZLDNotificationBridge handleRequest:argument];
                } @catch (NSException *exception) {
                    [ZLDLogger log:@"hook %@ 异常: %@", selectorName, exception];
                }
                NSValue *value = gOriginalIMPs[key];
                IMP originalIMP = value ? (IMP)value.pointerValue : NULL;
                if (originalIMP) {
                    ((void (*)(id, SEL, id))originalIMP)(target, selector, argument);
                }
            };

            method_setImplementation(methods[i], imp_implementationWithBlock(block));
            [ZLDLogger log:@"已 hook %@", key];
        }

        free(methods);
    }
}

#pragma mark - 系统岛宿主抓取

static BOOL ZLDClassDeclaresSelector(Class c, SEL sel) {
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    BOOL found = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(ms[i]) == sel) { found = YES; break; }
    }
    free(ms);
    return found;
}

static void ZLDInstallApertureHooks(void) {
    Class vc = NSClassFromString(@"SBSystemApertureViewController");
    if (!vc) {
        [ZLDLogger log:@"[sa] 本机没有 SBSystemApertureViewController"];
        return;
    }
    [ZLDLogger log:@"[sa] 已找到 SBSystemApertureViewController"];

    for (NSString *selName in @[@"viewDidLoad", @"viewDidLayoutSubviews",
                                 @"viewWillLayoutSubviews", @"layoutSubviews"]) {
        SEL sel = NSSelectorFromString(selName);
        if (!ZLDClassDeclaresSelector(vc, sel)) continue;
        Method m = class_getInstanceMethod(vc, sel);
        if (!m) continue;
        IMP orig = method_getImplementation(m);

        IMP block = imp_implementationWithBlock(^(id self) {
            ZLDApertureNoteHost(self);
            if (orig) ((void (*)(id, SEL))orig)(self, sel);
        });
        method_setImplementation(m, block);
        [ZLDLogger log:@"[sa] hook 宿主 %@", selName];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id app = [UIApplication sharedApplication];
        for (NSString *sel in @[@"systemApertureControllerForMainDisplay",
                                @"_systemApertureControllerForMainDisplay"]) {
            SEL s2 = NSSelectorFromString(sel);
            if (![app respondsToSelector:s2]) continue;
            id c = ((id (*)(id, SEL))objc_msgSend)(app, s2);
            [ZLDLogger log:@"[sa] app.%@ -> %@", sel, c ? NSStringFromClass([c class]) : @"nil"];
            if (c) ZLDApertureNoteHost(c);
        }
    });
}

#pragma mark - 设置变化监听

static void ZLDPreferencesCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object,
                                   CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [ZLDConfig reload];
        [ZLDLogger log:@"设置已更新"];
    });
}

static void ZLDInstallObservers(void) {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, ZLDPreferencesCallback,
        (__bridge CFStringRef)@(kZLDChangedNotification), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

#pragma mark - 入口

%ctor {
    @autoreleasepool {
        [ZLDLogger setup];
        [ZLDLogger log:@"真灵动岛 已加载到 %@", [[NSBundle mainBundle] bundleIdentifier]];

        // 岛内点击动作: 0 默认(打开 App) / 1 快捷回复(收起) / 2 忽略(无操作)
        ZLDApertureSetTapHandler(^(NSString *bundleID) {
            NSInteger action = [ZLDConfig tapAction];
            if (action == 2) return;
            if (action == 1) { ZLDApertureDismiss(); return; }
            ZLDOpenApp(bundleID);
        });

        ZLDInstallNotificationHooks();
        ZLDInstallApertureHooks();
        ZLDInstallObservers();

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [ZLDIslandPresenter probeAPI];
        });
    }
}
