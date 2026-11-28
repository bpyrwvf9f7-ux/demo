// ============================================================================
// 真灵动岛 (ZhenLingDongIsland) — SpringBoard 注入插件
// 目标: iPhone 14 Pro Max / iOS 16.1.1 / Dopamine rootless
//
// 工作流程:
//   1. 拦截 BulletinBoard / SpringBoard 收到的通知
//   2. 仅处理「设置中勾选过的应用」
//   3. 把通知元数据交给系统原生灵动岛通道(Live Activity / 通知 presenter)
//      —— 本工程不绘制任何自定义胶囊视图; 原生通道不可用时回退到系统原横幅
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <notify.h>

// 私有框架类不导入头文件, 全部运行时解析, 保证编译期不依赖 class-dump 结果
@class BBBulletin;

static NSString *const ZLDDefaultsIdentifier = @"com.zhenlingdongisland";
static NSString *const ZLDPrefsChangedNotification = @"com.zhenlingdongisland/ReloadPrefs";

// ----------------------------------------------------------------------------
// 设置读取(与 Preferences 包使用同一 suite)
// ----------------------------------------------------------------------------
@interface ZLDConfig : NSObject
+ (NSUserDefaults *)defaults;
+ (void)reload;
+ (BOOL)enabled;
+ (NSInteger)style;                 // 0 标准 / 1 紧凑 / 2 迷你
+ (NSInteger)tapAction;             // 0 打开应用 / 1 快捷回复 / 2 忽略
+ (NSInteger)pullAction;           // 0 默认事件 / 1 快捷回复 / 2 无
+ (BOOL)disableLandscape;
+ (BOOL)hideAfterScroll;
+ (double)scrollSpeed;
+ (double)dwellDuration;
+ (BOOL)closeOnBackground;
+ (BOOL)shouldSuppressBanner;
+ (BOOL)isAppSelected:(NSString *)bundleID;
@end

@implementation ZLDConfig

+ (NSUserDefaults *)defaults {
    return [[NSUserDefaults alloc] initWithSuiteName:ZLDDefaultsIdentifier];
}

+ (void)reload {
    // suite defaults 在每次读取时同步; 这里保留接口, 便于后续加内存缓存
    [self.defaults synchronize];
}

+ (BOOL)enabled {
    id v = [self.defaults objectForKey:@"enabled"];
    return v ? [v boolValue] : YES;
}

+ (NSInteger)style {
    id v = [self.defaults objectForKey:@"style"];
    return v ? [v integerValue] : 2; // 默认迷你
}

+ (NSInteger)tapAction {
    id v = [self.defaults objectForKey:@"tapAction"];
    return v ? [v integerValue] : 0;
}

+ (NSInteger)pullAction {
    id v = [self.defaults objectForKey:@"pullAction"];
    return v ? [v integerValue] : 1;
}

+ (BOOL)disableLandscape {
    id v = [self.defaults objectForKey:@"disableLandscape"];
    return v ? [v boolValue] : YES;
}

+ (BOOL)hideAfterScroll {
    id v = [self.defaults objectForKey:@"hideAfterScroll"];
    return v ? [v boolValue] : YES;
}

+ (double)scrollSpeed {
    id v = [self.defaults objectForKey:@"scrollSpeed"];
    return v ? [v doubleValue] : 8.0;
}

+ (double)dwellDuration {
    id v = [self.defaults objectForKey:@"dwellDuration"];
    return v ? [v doubleValue] : 6.0;
}

+ (BOOL)closeOnBackground {
    id v = [self.defaults objectForKey:@"closeOnBackground"];
    return v ? [v boolValue] : NO;
}

+ (BOOL)shouldSuppressBanner {
    // 拦截后是否同时隐藏系统原横幅; 默认保留原横幅作为兜底
    id v = [self.defaults objectForKey:@"suppressBanner"];
    return v ? [v boolValue] : NO;
}

+ (BOOL)isAppSelected:(NSString *)bundleID {
    if (bundleID.length == 0) return NO;
    NSArray *apps = [self.defaults arrayForKey:@"selectedApps"];
    return apps ? [apps containsObject:bundleID] : NO;
}

@end

// ----------------------------------------------------------------------------
// 通知元数据提取(全部走 KVC, 避免编译期依赖 BulletinBoard 私有头)
// ----------------------------------------------------------------------------
static NSString *ZLDKey(id obj, NSString *key) {
    if (!obj) return nil;
    id v = [obj valueForKey:key];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static NSDictionary *ZLDPayloadFromBulletin(BBBulletin *bulletin) {
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];

    NSString *sectionID = ZLDKey(bulletin, @"sectionID");
    NSString *title     = ZLDKey(bulletin, @"title");
    NSString *subtitle  = ZLDKey(bulletin, @"subtitle");
    NSString *message   = ZLDKey(bulletin, @"message");
    NSString *threadID  = ZLDKey(bulletin, @"threadID");
    NSString *recordID  = ZLDKey(bulletin, @"recordID");

    payload[@"bundleID"]   = sectionID ?: @"";
    payload[@"title"]      = title ?: @"";
    payload[@"subtitle"]   = subtitle ?: @"";
    payload[@"body"]       = message ?: @"";
    payload[@"threadID"]   = threadID ?: @"";
    payload[@"recordID"]   = recordID ?: sectionID ?: @"";

    return [payload copy];
}

// ----------------------------------------------------------------------------
// 原生灵动岛 presenter
// 说明: iOS 未公开「把第三方普通通知投递到灵动岛」的 API。越狱环境下只能对接
// SpringBoard / ActivityKit 的私有 presenter。下面对候选私有类做运行时探测,
// 类或方法在当前固件上不存在时静默回退, 不会崩溃, 也不会自绘 UI。
// 私有类名 / selector 需在设备上 class-dump 后在 zld_nativePresentWithPayload 内核对。
// ----------------------------------------------------------------------------
@interface ZLDIslandPresenter : NSObject
+ (void)presentBulletin:(BBBulletin *)bulletin;
@end

@implementation ZLDIslandPresenter

// 候选私有 presenter 类(仅探测, 不保证 iOS 16.1.1 上存在)
+ (NSArray *)presenterCandidateClasses {
    return @[
        @"SBDynamicIslandPresenter",
        @"BBSDynamicIslandNotification",
        @"ATXActivityRequest",
        @"ATXLiveActivity",
        @"BAActivity"
    ];
}

+ (BOOL)nativeChannelAvailable {
    for (NSString *name in [self presenterCandidateClasses]) {
        if (NSClassFromString(name)) return YES;
    }
    return NO;
}

// 原生通道对接点: 把 payload 交给系统 presenter。
// TODO(设备核对): 用 `class-dump -H /System/Library/SpringBoard.app/SpringBoard`
// 以及对 ActivityKit 私有头核对真实类名与 selector 后, 在此处完成消息调用。
+ (BOOL)zld_nativePresentWithPayload:(NSDictionary *)payload
                            config:(NSDictionary *)config {
    Class presenter = Nil;
    for (NSString *name in [self presenterCandidateClasses]) {
        presenter = NSClassFromString(name);
        if (presenter) break;
    }
    if (!presenter) return NO;

    // 当前固件未核对到稳定的公开私有 selector, 这里只组装好参数并返回 NO,
    // 由调用方回退到系统原横幅, 避免向未知方法发消息导致 SpringBoard 崩溃。
    // 核对完成后在此处补全:
    //   [presenter performSelector:@selector(...) withObject:payload ...];
    return NO;
}

+ (void)presentBulletin:(BBBulletin *)bulletin {
    NSDictionary *payload = ZLDPayloadFromBulletin(bulletin);
    if (payload[@"bundleID"] == nil || [payload[@"bundleID"] isEqualToString:@""]) return;

    // 横屏禁用检查
    if ([ZLDConfig disableLandscape]) {
        UIInterfaceOrientation ori = [UIApplication sharedApplication].statusBarOrientation;
        if (UIInterfaceOrientationIsLandscape(ori)) return;
    }

    NSMutableDictionary *config = [NSMutableDictionary dictionary];
    config[@"style"]            = @([ZLDConfig style]);
    config[@"tapAction"]        = @([ZLDConfig tapAction]);
    config[@"pullAction"]       = @([ZLDConfig pullAction]);
    config[@"hideAfterScroll"]  = @([ZLDConfig hideAfterScroll]);
    config[@"scrollSpeed"]      = @([ZLDConfig scrollSpeed]);
    config[@"dwellDuration"]     = @([ZLDConfig dwellDuration]);
    config[@"closeOnBackground"] = @([ZLDConfig closeOnBackground]);

    NSDictionary *fullPayload = @{
        @"bulletin": payload,
        @"config":   config
    };

    BOOL delivered = [self zld_nativePresentWithPayload:fullPayload config:config];
    if (!delivered) {
        // 回退: 不做任何自定义绘制, 通知继续走系统原生通道
        NSLog(@"[ZLDIsland] native channel unavailable, fallback to system banner: %@", payload[@"bundleID"]);
    }
}

@end

// ----------------------------------------------------------------------------
// 通知拦截
// 不同 iOS 版本 / SpringBoard 构建上, 通知入口方法名可能不同。这里 hook 多个
// 候选入口, 并用 recordID 去重, 避免同一条通知被重复处理。
// ----------------------------------------------------------------------------
static NSMutableSet *ZLDProcessedIDs(void) {
    static NSMutableSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

// 仅判断: 总开关开启 且 该应用在勾选列表中
static BOOL ZLDBulletinMatches(BBBulletin *bulletin) {
    if (![ZLDConfig enabled]) return NO;
    NSDictionary *payload = ZLDPayloadFromBulletin(bulletin);
    NSString *bundleID = payload[@"bundleID"];
    return [ZLDConfig isAppSelected:bundleID];
}

// 去重: 首次处理返回 YES 并记录 recordID; 重复通知返回 NO
static BOOL ZLDMarkProcessed(BBBulletin *bulletin) {
    NSDictionary *payload = ZLDPayloadFromBulletin(bulletin);
    NSString *recordID = payload[@"recordID"];
    if (recordID.length == 0) return YES;
    if ([ZLDProcessedIDs() containsObject:recordID]) return NO;
    [ZLDProcessedIDs() addObject:recordID];
    return YES;
}

static void ZLDHandleBulletin(BBBulletin *bulletin) {
    if (!ZLDBulletinMatches(bulletin)) return;
    if (!ZLDMarkProcessed(bulletin)) return;
    [ZLDIslandPresenter presentBulletin:bulletin];
}

%hook SBUserNotificationManager

- (void)addBulletin:(BBBulletin *)arg1 {
    if (ZLDBulletinMatches(arg1)) {
        ZLDHandleBulletin(arg1);
        if ([ZLDConfig shouldSuppressBanner]) return; // 拦截原横幅
    }
    %orig;
}

- (void)addBulletin:(BBBulletin *)arg1 fromSectionID:(NSString *)sectionID {
    if (ZLDBulletinMatches(arg1)) {
        ZLDHandleBulletin(arg1);
        if ([ZLDConfig shouldSuppressBanner]) return;
    }
    %orig;
}

%end

// 备用入口说明: 部分固件上通知会先经过 BBBulletinRequest / BBSectionInfo 投递。
// 这一路径的对象类型与 BBBulletin 不同, 需在设备 class-dump 核对后再补 hook,
// 此处不注册, 避免误处理。

%ctor {
    // 监听 Preferences 修改, 重新读取设置
    notify_handler_t handler = ^(int token) {
        [ZLDConfig reload];
    };
    int token;
    notify_register_dispatch([ZLDPrefsChangedNotification UTF8String], &token,
                             dispatch_get_main_queue(), handler);

    [ZLDConfig reload];
    NSLog(@"[ZLDIsland] tweak loaded (SpringBoard)");
}
