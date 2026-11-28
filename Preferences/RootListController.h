#import <UIKit/UIKit.h>

// Preferences.framework 私有类前向声明(Theos SDK 不提供完整头文件)
@interface PSListController : UITableViewController
@property(nonatomic, retain) NSMutableArray *specifiers;
@end

@interface PSSpecifier : NSObject
+ (PSSpecifier *)preferenceSpecifierNamed:(NSString *)name
                                   target:(id)target
                                      set:(SEL)setSel
                                      get:(SEL)getSel
                                     detail:(Class)detail
                                      cell:(NSInteger)cell
                                      edit:(Class)edit;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface RootListController : PSListController
@property(nonatomic, retain) NSMutableArray *specifiers;
@end
