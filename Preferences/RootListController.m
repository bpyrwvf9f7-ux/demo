#import "RootListController.h"
#import <notify.h>

static NSString *const ZLDDefaultsIdentifier = @"com.zhenlingdongisland";
static NSString *const ZLDPrefsChangedNotification = @"com.zhenlingdongisland/ReloadPrefs";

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

- (NSUserDefaults *)defaults {
    return [[NSUserDefaults alloc] initWithSuiteName:ZLDDefaultsIdentifier];
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [super specifiers];
        if (!_specifiers) _specifiers = [NSMutableArray array];
        [self appendApplicationSpecifiers];
    }
    return _specifiers;
}

- (NSArray *)installedApplications {
    LSApplicationWorkspace *ws = [LSApplicationWorkspace defaultWorkspace];
    NSArray *proxies = [ws allApplications] ?: @[];
    NSMutableArray *result = [NSMutableArray array];

    for (LSApplicationProxy *proxy in proxies) {
        NSString *bid = proxy.bundleIdentifier;
        if (bid.length == 0) continue;
        NSString *name = proxy.localizedName.length ? proxy.localizedName : bid;
        [result addObject:@{@"name": name, @"bundleID": bid}];
    }

    [result sortUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]
    ]];
    return result;
}

- (void)appendApplicationSpecifiers {
    PSSpecifier *group = [[PSSpecifier alloc] init];
    [group setProperty:@"PSGroupCell" forKey:@"cell"];
    [group setProperty:@"已安装应用" forKey:@"label"];
    [group setProperty:@"勾选后, 该应用的通知将被拦截并投递到灵动岛。" forKey:@"footerText"];
    [_specifiers addObject:group];

    for (NSDictionary *app in [self installedApplications]) {
        NSString *name = app[@"name"];
        NSString *bid  = app[@"bundleID"];

        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                           target:self
                                                              set:@selector(setAppEnabled:specifier:)
                                                              get:@selector(isAppEnabled:)
                                                            detail:nil
                                                              cell:0
                                                              edit:nil];
        [spec setProperty:@"PSSwitchCell" forKey:@"cell"];
        [spec setProperty:bid forKey:@"bundleID"];
        [_specifiers addObject:spec];
    }
}

- (id)isAppEnabled:(PSSpecifier *)spec {
    NSString *bid = [spec propertyForKey:@"bundleID"];
    NSArray *selected = [self.defaults arrayForKey:@"selectedApps"] ?: @[];
    return @([selected containsObject:bid]);
}

- (void)setAppEnabled:(id)value specifier:(PSSpecifier *)spec {
    NSString *bid = [spec propertyForKey:@"bundleID"];
    NSMutableArray *selected = [[self.defaults arrayForKey:@"selectedApps"] ?: @[] mutableCopy];

    if ([value boolValue]) {
        if (![selected containsObject:bid]) [selected addObject:bid];
    } else {
        [selected removeObject:bid];
    }

    [self.defaults setObject:selected forKey:@"selectedApps"];
    [self.defaults synchronize];
    notify_post([ZLDPrefsChangedNotification UTF8String]);
}

@end
