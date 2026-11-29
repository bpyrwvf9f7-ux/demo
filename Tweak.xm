// ============================================================================
// 真灵动岛 (ZhenLingDongIsland) — SpringBoard 注入插件
// 目标: iPhone 14 Pro Max / iOS 16.1.1 / Dopamine rootless
//
// 流程:
//   1. 动态 hook 通知展示入口(按方法特征匹配, 不依赖固定方法名)
//   2. 仅处理「设置中勾选过的应用」, 提取标题 / 正文 / bundleID
//   3. 交给系统原生灵动岛通道(对接点见 ZLDIslandPresenter)
//      —— 本插件不绘制任何自定义胶囊视图; 通道未命中时回退系统原横幅
//   4. 诊断日志与私有接口探测写入 /var/mobile/Library/Logs/ZhenLingDongIsland/
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <CoreFoundation/CoreFoundation.h>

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
    // 每次读取直接解析 plist, 这里保留接口便于后续加缓存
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

#pragma mark - 原生灵动岛 presenter(对接点, 不自绘)

@interface ZLDIslandPresenter : NSObject
+ (void)presentTitle:(NSString *)title message:(NSString *)message bundleID:(NSString *)bundleID;
+ (void)probeAPI;
@end

@implementation ZLDIslandPresenter

+ (void)presentTitle:(NSString *)title message:(NSString *)message bundleID:(NSString *)bundleID {
    // 原生通道对接点: iOS 未开放把普通通知投递进灵动岛的公开 API。
    // 私有 presenter / Live Activity 类名与 selector 需按 api.txt 在设备上核对后补全。
    // 补全前不绘制任何自定义视图, 通知回退系统原横幅。
    [ZLDLogger log:@"presenter 待对接 | bid=%@ title=%@ message=%@", bundleID, title, message];
}

+ (void)probeAPI {
    @autoreleasepool {
        NSMutableString *output = [NSMutableString string];
        [output appendFormat:@"# ZhenLingDongIsland API probe\n# date: %@\n# device: %@ / iOS %@\n\n",
            [NSDate date],
            [[UIDevice currentDevice] model],
            [[UIDevice currentDevice] systemVersion]];

        NSArray *frameworks = [[NSFileManager defaultManager]
            contentsOfDirectoryAtPath:@"/System/Library/PrivateFrameworks" error:NULL];
        for (NSString *framework in frameworks) {
            if ([framework.lowercaseString containsString:@"island"]) {
                [output appendFormat:@"framework: %@\n", framework];
            }
        }
        [output appendString:@"\n"];

        int classCount = objc_getClassList(NULL, 0);
        if (classCount > 0) {
            Class *classes = (Class *)malloc(sizeof(Class) * classCount);
            if (classes) {
                classCount = objc_getClassList(classes, classCount);
                NSMutableArray<NSString *> *names = [NSMutableArray array];
                for (int i = 0; i < classCount; i++) {
                    NSString *name = NSStringFromClass(classes[i]);
                    if ([name.lowercaseString containsString:@"island"]) [names addObject:name];
                }
                free(classes);

                [names sortUsingSelector:@selector(compare:)];
                for (NSString *name in names) {
                    Class cls = objc_getClass(name.UTF8String);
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
        NSString *title = ZLDStringFromObject(content, @[@"title", @"header"]);
        NSString *message = ZLDStringFromObject(content, @[@"message", @"body"]);
        if (message.length == 0) message = ZLDStringFromObject(content, @[@"subtitle"]);
        if (message.length == 0) { message = title; title = nil; }
        if (message.length == 0) return;
        if (title.length == 0) title = @"新通知";

        NSString *bundleID = ZLDStringFromObject(request,
            @[@"bundleIdentifier", @"sectionIdentifier",
              @"topIconBundleIdentifier", @"applicationBundleIdentifier"]);
        if (bundleID.length == 0) bundleID = ZLDStringFromObject(content, @[@"bundleIdentifier"]);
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
        ZLDInstallNotificationHooks();
        ZLDInstallObservers();

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [ZLDIslandPresenter probeAPI];
        });
    }
}
