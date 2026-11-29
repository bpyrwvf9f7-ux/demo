#import "AppListController.h"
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

@implementation AppListController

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

#pragma mark - Specifiers

- (NSMutableArray *)specifiers {
    if (_specifiers == nil) {
        NSMutableArray *specifiers = [NSMutableArray array];

        PSSpecifier *group = [PSSpecifier groupSpecifierWithName:@"选择上岛应用"];
        [group setProperty:@"只有在此勾选的应用, 其通知才会被拦截并投递到灵动岛。" forKey:@"footerText"];
        [specifiers addObject:group];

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

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择上岛应用";
}

@end
