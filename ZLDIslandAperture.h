#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 把一条通知内容作为元素注册进系统灵动岛(Aperture)管理器。
// 返回 YES 表示已成功注册到系统岛; NO 表示找不到管理器或注册失败, 回退系统横幅。
BOOL ZLDAperturePresent(NSString *title,
                        NSString *message,
                        NSString *bundleID,
                        NSString *appName,
                        UIImage * _Nullable icon);

// 注销当前岛上元素(超时/手动收起时调用)。
void ZLDApertureDismiss(void);

// 由宿主控制器 hook 回调, 记录系统岛宿主对象, 便于解析管理器。
void ZLDApertureNoteHost(id hostObject);

// 探测文本: 宿主/管理器/注册入口可用性, 写入诊断日志。
NSString *ZLDApertureProbeText(void);

// 注册岛内点击回调(由 Tweak 侧注入, 用于打开 App / 收起 / 无操作)。
void ZLDApertureSetTapHandler(void (^handler)(NSString *bundleID));

NS_ASSUME_NONNULL_END
