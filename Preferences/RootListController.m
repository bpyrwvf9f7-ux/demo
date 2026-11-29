#import "RootListController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

static NSString *const kZLDPath = @"/var/mobile/Library/Preferences/com.zhenlingdongisland.plist";
static const char *const kZLDChangedNotification = "com.zhenlingdongisland/ReloadPrefs";

// 应用列表(私有框架, 运行时解析)
@interface LSApplicationProxy : NSObject
@property(nonatomic, readonly) NSString *bundleIdentifier;
@property(nonatomic, readonly) NSString *localizedName;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allApplications;
@end

@implementation RootListController

- (NSMutableDictionary *)prefsDict {
    return [NSMutableDictionary dictionaryWithContentsOfFile:kZLDPath] ?: [NSMutableDictionary dictionary];
}

- (void)saveDict:(NSDictionary *)dictionary {
    [dictionary writeToFile:kZLDPath atomically:YES];
}

- (NSMutableArray *)selectedApps {
    NSArray *apps = [self prefsDict][@"selectedApps"];
    return [apps mutableCopy] ?: [NSMutableArray array];
}

#pragma mark - 通用读写

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return nil;
    id value = [self prefsDict][key];
    return value ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    NSMutableDictionary *dictionary = [self prefsDict];
    dictionary[key] = value;
    [self saveDict:dictionary];
    notify_post(kZLDChangedNotification);
}

#pragma mark - 应用勾选读写

- (id)isAppEnabled:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"bundleID"];
    return @([[self selectedApps] containsObject:bundleID]);
}

- (void)setAppEnabled:(id)value specifier:(PSSpecifier *)specifier {
    NSString *bundleID = [specifier propertyForKey:@"bundleID"];
    NSMutableArray *apps = [self selectedApps];
    if ([value boolValue]) {
        if (![apps containsObject:bundleID]) [apps addObject:bundleID];
    } else {
        [apps removeObject:bundleID];
    }
    NSMutableDictionary *dictionary = [self prefsDict];
    dictionary[@"selectedApps"] = apps;
    [self saveDict:dictionary];
    notify_post(kZLDChangedNotification);
}

#pragma mark - Specifier 构造

- (PSSpecifier *)group:(NSString *)name footer:(NSString *)footer {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:name];
    if (footer) [group setProperty:footer forKey:@"footerText"];
    return group;
}

- (PSSpecifier *)switchNamed:(NSString *)name key:(NSString *)key def:(BOOL)def {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                         cell:PSSwitchCell
                                                         edit:nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(def) forKey:@"default"];
    return spec;
}

- (PSSpecifier *)sliderNamed:(NSString *)name key:(NSString *)key
                          min:(double)min max:(double)max def:(double)def {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                         cell:PSSliderCell
                                                         edit:nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(min) forKey:@"min"];
    [spec setProperty:@(max) forKey:@"max"];
    [spec setProperty:@(def) forKey:@"default"];
    [spec setProperty:@YES forKey:@"isContinuous"];
    [spec setProperty:@YES forKey:@"showValue"];
    return spec;
}

- (PSSpecifier *)multiNamed:(NSString *)name key:(NSString *)key
                     values:(NSArray *)values titles:(NSArray *)titles def:(NSInteger)def {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                         cell:0
                                                         edit:nil];
    [spec setProperty:@"PSMultiValueSpecifier" forKey:@"cell"];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:values forKey:@"values"];
    [spec setProperty:titles forKey:@"titles"];
    [spec setProperty:@(def) forKey:@"default"];
    return spec;
}

#pragma mark - 应用列表

- (NSArray *)installedApplications {
    LSApplicationWorkspace *workspace = [LSApplicationWorkspace defaultWorkspace];
    NSArray *proxies = [workspace allApplications] ?: @[];
    NSMutableArray *result = [NSMutableArray array];
    for (LSApplicationProxy *proxy in proxies) {
        NSString *bundleID = proxy.bundleIdentifier;
        if (bundleID.length == 0) continue;
        NSString *name = proxy.localizedName.length ? proxy.localizedName : bundleID;
        [result addObject:@{@"name": name, @"bundleID": bundleID}];
    }
    [result sortUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]
    ]];
    return result;
}

#pragma mark - Specifiers

- (NSMutableArray *)specifiers {
    if (_specifiers == nil) {
        NSMutableArray *specifiers = [NSMutableArray array];

        [specifiers addObject:[self group:@"真灵动岛设置"
                                   footer:@"将所选应用的通知投递到灵动岛展示，使用系统原生灵动岛通道。"]];
        [specifiers addObject:[self switchNamed:@"开启真灵动岛" key:@"enabled" def:YES]];

        [specifiers addObject:[self group:@"灵动岛通知窗口样式选择"
                                   footer:@"三种样式:\n1. 图标+时间+App名称+标题+双行内容(不滚动)\n2. 图标+时间+App名称+标题+单行内容(滚动)\n3. 图标+时间+App名称+标题+内容(同行滚动)"]];
        [specifiers addObject:[self multiNamed:@"窗口样式" key:@"style"
                                        values:@[@0, @1, @2] titles:@[@"标准", @"紧凑", @"迷你"] def:2]];

        [specifiers addObject:[self group:@"点击 / 下拉手势操作"
                                   footer:@"提示: 下拉手势在横屏时禁用, 以防止跳转。"]];
        [specifiers addObject:[self multiNamed:@"点击事件操作" key:@"tapAction"
                                        values:@[@0, @1, @2] titles:@[@"默认事件", @"快捷回复", @"忽略"] def:0]];
        [specifiers addObject:[self multiNamed:@"下拉手势操作" key:@"pullAction"
                                        values:@[@0, @1, @2] titles:@[@"默认事件", @"快捷回复", @"无"] def:1]];

        [specifiers addObject:[self group:@"其他设置"
                                   footer:@"建议开启横屏禁用灵动岛, 以获得更好的下拉等操作支持。"]];
        [specifiers addObject:[self switchNamed:@"横屏禁灵动岛" key:@"disableLandscape" def:YES]];
        [specifiers addObject:[self switchNamed:@"滚动结束隐藏" key:@"hideAfterScroll" def:YES]];
        [specifiers addObject:[self sliderNamed:@"内容滚动速度" key:@"scrollSpeed" min:0.1 max:10.0 def:8.0]];
        [specifiers addObject:[self sliderNamed:@"通知停留时长" key:@"dwellDuration" min:1.0 max:15.0 def:6.0]];
        [specifiers addObject:[self switchNamed:@"退后台关灵动岛" key:@"closeOnBackground" def:NO]];
        [specifiers addObject:[self switchNamed:@"拦截后隐藏系统原横幅" key:@"suppressBanner" def:NO]];

        [specifiers addObject:[self group:@"选择需要投递到灵动岛的应用"
                                   footer:@"只有在此勾选的应用, 其通知才会被拦截并投递到灵动岛。"]];
        for (NSDictionary *app in [self installedApplications]) {
            PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:app[@"name"]
                                                               target:self
                                                                  set:@selector(setAppEnabled:specifier:)
                                                                  get:@selector(isAppEnabled:)
                                                               detail:nil
                                                                 cell:PSSwitchCell
                                                                 edit:nil];
            [spec setProperty:app[@"bundleID"] forKey:@"bundleID"];
            [specifiers addObject:spec];
        }

        _specifiers = specifiers;
    }
    return _specifiers;
}

@end
