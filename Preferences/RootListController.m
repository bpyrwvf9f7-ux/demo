#import "RootListController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

static NSString *const kZLDPath = @"/var/mobile/Library/Preferences/com.zhenlingdongisland.plist";
static const char *const kZLDChangedNotification = "com.zhenlingdongisland/ReloadPrefs";

@implementation RootListController

- (NSMutableDictionary *)prefsDict {
    return [NSMutableDictionary dictionaryWithContentsOfFile:kZLDPath] ?: [NSMutableDictionary dictionary];
}

- (void)saveDict:(NSDictionary *)dictionary {
    [dictionary writeToFile:kZLDPath atomically:YES];
}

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

- (NSMutableArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"真灵动岛";
}

@end
