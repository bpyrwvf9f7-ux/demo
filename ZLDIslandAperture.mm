// ============================================================================
// 系统灵动岛(Aperture)元素注册层
// 借鉴同类越狱插件在 iOS 16 上的可行路径: 把内容元素注册进系统 Aperture 管理器,
// 由系统岛外壳承载; 插件只提供各布局位的内容视图, 不另起独立悬浮窗口。
// 找不到可注册的管理器时返回 NO, 通知回退系统原横幅。
// ============================================================================

#import "ZLDIslandAperture.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kZLDAPrefsPath = @"/var/mobile/Library/Preferences/com.zhenlingdongisland.plist";
static NSString *const kZLDAALogDir = @"/var/mobile/Library/Logs/ZhenLingDongIsland";
static NSString *const kZLDAALogFile = @"/var/mobile/Library/Logs/ZhenLingDongIsland/zld.log";

#pragma mark - 日志

static void ZLDALog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    [[NSFileManager defaultManager] createDirectoryAtPath:kZLDAALogDir
                             withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], body];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kZLDAALogFile];
    if (!fh) {
        [line writeToFile:kZLDAALogFile atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        return;
    }
    @try { [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; }
    @catch (__unused NSException *e) {}
    [fh closeFile];
}

#pragma mark - 配置读取

static NSDictionary *ZLDAPrefs(void) {
    return [NSDictionary dictionaryWithContentsOfFile:kZLDAPrefsPath] ?: @{};
}

static NSInteger ZLDAStyle(void) {
    id v = ZLDAPrefs()[@"style"];
    NSInteger s = v ? [v integerValue] : 2;
    return (s < 0) ? 0 : (s > 2 ? 2 : s);
}

static double ZLDADuration(void) {
    id v = ZLDAPrefs()[@"dwellDuration"];
    double d = v ? [v doubleValue] : 6.0;
    return (d < 1.0) ? 1.0 : (d > 30.0 ? 30.0 : d);
}

static BOOL ZLDALandscapeBlock(void) {
    id v = ZLDAPrefs()[@"disableLandscape"];
    return v ? [v boolValue] : YES;
}

#pragma mark - 安全调用

static id ZLDASend0(id obj, NSString *selName) {
    if (!obj) return nil;
    SEL s = NSSelectorFromString(selName);
    if (![obj respondsToSelector:s]) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(obj, s); }
    @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 协议兜底

static const char *ZLDStripQualifiers(const char *t) {
    if (!t) return NULL;
    while (*t) {
        char c = *t;
        if (c == 'r' || c == 'n' || c == 'N' || c == 'o' || c == 'O' ||
            c == 'R' || c == 'V' || c == 'A') { t++; continue; }
        break;
    }
    return t;
}

static IMP ZLDImpNil(void) {
    static IMP sImp = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sImp = imp_implementationWithBlock(^id(id obj) { (void)obj; return nil; });
    });
    return sImp;
}

static IMP ZLDImpZeroRect(void) {
    static IMP sImp = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sImp = imp_implementationWithBlock(^CGRect(id obj) { (void)obj; return CGRectZero; });
    });
    return sImp;
}

static IMP ZLDImpZeroSize(void) {
    static IMP sImp = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sImp = imp_implementationWithBlock(^CGSize(id obj) { (void)obj; return CGSizeZero; });
    });
    return sImp;
}

static IMP ZLDImpZeroPoint(void) {
    static IMP sImp = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sImp = imp_implementationWithBlock(^CGPoint(id obj) { (void)obj; return CGPointZero; });
    });
    return sImp;
}

static IMP ZLDImpZeroInsets(void) {
    static IMP sImp = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sImp = imp_implementationWithBlock(^UIEdgeInsets(id obj) { (void)obj; return UIEdgeInsetsZero; });
    });
    return sImp;
}

static IMP ZLDZeroIMP(const char *types) {
    const char *t = ZLDStripQualifiers(types);
    if (!t || *t != '{') return ZLDImpNil();
    if (!strncmp(t, "{CGRect", 7)) return ZLDImpZeroRect();
    if (!strncmp(t, "{CGSize", 7)) return ZLDImpZeroSize();
    if (!strncmp(t, "{CGPoint", 8)) return ZLDImpZeroPoint();
    if (!strncmp(t, "{UIEdgeInsets", 13)) return ZLDImpZeroInsets();
    return ZLDImpNil();
}

static IMP ZLDZeroIMPByName(SEL sel, const char *types) {
    if (types) return ZLDZeroIMP(types);
    NSString *n = NSStringFromSelector(sel);
    if ([n rangeOfString:@"frame"].location != NSNotFound ||
        [n rangeOfString:@"Rect"].location != NSNotFound) return ZLDImpZeroRect();
    if ([n rangeOfString:@"size"].location != NSNotFound ||
        [n rangeOfString:@"Size"].location != NSNotFound) return ZLDImpZeroSize();
    if ([n rangeOfString:@"inset"].location != NSNotFound ||
        [n rangeOfString:@"Inset"].location != NSNotFound) return ZLDImpZeroInsets();
    if ([n rangeOfString:@"point"].location != NSNotFound ||
        [n rangeOfString:@"Point"].location != NSNotFound) return ZLDImpZeroPoint();
    return ZLDImpNil();
}

static const char *ZLDProtocolTypesFor(SEL sel) {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });

    NSString *key = NSStringFromSelector(sel);
    NSValue *hit = cache[key];
    if (hit) return (const char *)hit.pointerValue;

    const char *found = NULL;
    unsigned int count = 0;
    Protocol *__unsafe_unretained *list = objc_copyProtocolList(&count);
    for (unsigned int i = 0; i < count && !found; i++) {
        const char *pn = protocol_getName(list[i]);
        if (!pn) continue;
        if (!(strstr(pn, "SAUI") || strstr(pn, "Element") || strstr(pn, "Aperture"))) continue;
        struct objc_method_description d = protocol_getMethodDescription(list[i], sel, YES, YES);
        if (d.name && d.types) { found = d.types; break; }
        d = protocol_getMethodDescription(list[i], sel, NO, YES);
        if (d.name && d.types) { found = d.types; break; }
    }
    if (list) free(list);
    if (found) cache[key] = [NSValue valueWithPointer:(const void *)found];
    return found;
}

static int ZLDAddZeroIfMissing(Class cls, SEL sel, const char *types) {
    if (!sel || !types) return 0;
    if (class_getInstanceMethod(cls, sel)) return 0;
    if (class_addMethod(cls, sel, ZLDZeroIMP(types), types)) {
        ZLDALog(@"[shim] %@ 补 %@", NSStringFromClass(cls), NSStringFromSelector(sel));
        return 1;
    }
    return 0;
}

static void ZLDInstallProtocolDefaults(Class cls) {
    unsigned int count = 0;
    Protocol *__unsafe_unretained *list = objc_copyProtocolList(&count);
    int added = 0;
    for (unsigned int i = 0; i < count; i++) {
        const char *pn = protocol_getName(list[i]);
        if (!pn) continue;
        if (!(strstr(pn, "SAUI") || strstr(pn, "Element") || strstr(pn, "Aperture"))) continue;

        unsigned int mc = 0;
        struct objc_method_description *ms = protocol_copyMethodDescriptionList(list[i], YES, YES, &mc);
        for (unsigned int j = 0; j < mc; j++) added += ZLDAddZeroIfMissing(cls, ms[j].name, ms[j].types);
        if (ms) free(ms);

        mc = 0;
        ms = protocol_copyMethodDescriptionList(list[i], NO, YES, &mc);
        for (unsigned int j = 0; j < mc; j++) added += ZLDAddZeroIfMissing(cls, ms[j].name, ms[j].types);
        if (ms) free(ms);
    }
    if (list) free(list);
    ZLDALog(@"[shim] %@ 协议兜底完成, 新增 %d 个", NSStringFromClass(cls), added);
}

#pragma mark - 点击回调

static void (^gTapHandler)(NSString *bundleID) = nil;

void ZLDApertureSetTapHandler(void (^handler)(NSString *bundleID)) {
    gTapHandler = [handler copy];
}

#pragma mark - 内容视图

@interface ZLDIslandView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *appLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *bodyLabel;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, assign) NSInteger role; // 0=最小 1=主要 2=次要
@end

@implementation ZLDIslandView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;

        _iconView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.layer.cornerRadius = 5.0;
        _iconView.layer.masksToBounds = YES;
        [self addSubview:_iconView];

        _appLabel = [self labelWithSize:10.5 weight:UIFontWeightSemibold color:[UIColor whiteColor]];
        _titleLabel = [self labelWithSize:12.0 weight:UIFontWeightSemibold color:[UIColor whiteColor]];
        _bodyLabel = [self labelWithSize:11.5 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.92 alpha:1.0]];
        _bodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        [self addSubview:_appLabel];
        [self addSubview:_titleLabel];
        [self addSubview:_bodyLabel];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap)];
        [self addGestureRecognizer:tap];
        self.userInteractionEnabled = YES;
    }
    return self;
}

- (UILabel *)labelWithSize:(CGFloat)size weight:(UIFontWeight)w color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] init];
    l.font = [UIFont systemFontOfSize:size weight:w];
    l.textColor = color;
    l.numberOfLines = 1;
    return l;
}

- (void)onTap {
    NSString *bid = self.bundleID;
    ZLDALog(@"[tap] 岛内点击 %@", bid);
    if (bid.length && gTapHandler) {
        dispatch_async(dispatch_get_main_queue(), ^{ gTapHandler(bid); });
    }
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(UIViewNoIntrinsicMetric, self.role == 0 ? 22 : 34);
}

- (void)applyIcon:(UIImage *)icon
          appName:(NSString *)appName
            title:(NSString *)title
             body:(NSString *)body
         bundleID:(NSString *)bundleID
             role:(NSInteger)role {
    self.bundleID = bundleID;
    self.role = role;
    self.iconView.image = icon;
    self.appLabel.text = appName;
    self.titleLabel.text = title;
    self.bodyLabel.text = body;

    BOOL minimal = (role == 0);
    self.appLabel.hidden = minimal;
    self.titleLabel.hidden = minimal;
    self.bodyLabel.hidden = minimal;
    self.iconView.hidden = NO;

    [self setNeedsLayout];
    [self layoutNow];
}

- (void)layoutNow {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 1 || h < 1) return;

    if (self.role == 0) {
        self.iconView.frame = CGRectMake(round((w - 20) / 2), round((h - 20) / 2), 20, 20);
        return;
    }
    CGFloat iconSize = 20;
    self.iconView.frame = CGRectMake(2, round((h - iconSize) / 2), iconSize, iconSize);
    CGFloat textX = iconSize + 7;
    CGFloat textW = w - textX - 2;
    if (textW < 20) textW = 20;
    self.appLabel.frame = CGRectMake(textX, 2, textW, 13);
    self.titleLabel.frame = CGRectMake(textX, 15, textW, 15);
    self.bodyLabel.frame = CGRectMake(textX, 30, textW, 15);

    if (self.role == 2) {
        self.iconView.frame = CGRectMake(2, round((h - 18) / 2), 18, 18);
        self.appLabel.hidden = YES;
        self.titleLabel.hidden = YES;
        self.bodyLabel.hidden = YES;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutNow];
}

@end

#pragma mark - 内容提供者

@interface ZLDProvider : NSObject
@property (nonatomic, strong) ZLDIslandView *view;
@end

@implementation ZLDProvider

+ (void)initialize {
    if (self == [ZLDProvider class]) ZLDInstallProtocolDefaults(self);
}

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    if ([ZLDIslandView instancesRespondToSelector:sel]) return NO;
    const char *types = ZLDProtocolTypesFor(sel);
    ZLDALog(@"[shim] ZLDProvider 缺 %@ types=%s", NSStringFromSelector(sel), types ? types : "nil");
    IMP imp = ZLDZeroIMPByName(sel, types);
    return class_addMethod(self, sel, imp, types ? types : "@@:");
}

- (UIView *)contentView { return self.view; }
- (UIView *)view { return _view; }
- (UIView *)providedContentView { return self.view; }
- (UIView *)providedView {
    ZLDALog(@"[probe] provider.providedView frame=%@", NSStringFromCGRect(self.view.frame));
    return self.view;
}
- (UIView *)contentViewProvider { return self.view; }
- (id)elementViewProvider { return self.view; }
- (CGFloat)priority { return 1.0; }
- (BOOL)isContentProvider { return YES; }

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) return YES;
    return [self.view respondsToSelector:aSelector];
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    if (self.view && [self.view respondsToSelector:aSelector]) return self.view;
    return nil;
}

@end

#pragma mark - 元素

@interface ZLDElement : NSObject
@property (nonatomic, copy) NSString *elementIdentifier;
@property (nonatomic, strong) NSUUID *clientIdentifier;
@property (nonatomic, weak) id elementHost;
@property (nonatomic, strong) UIColor *keyColor;
@property (nonatomic, assign) NSInteger layoutMode;
@property (nonatomic, assign) NSInteger preferredLayoutMode;
@property (nonatomic, assign) NSInteger minSupportedLayoutMode;
@property (nonatomic, assign) NSInteger maxSupportedLayoutMode;
@property (nonatomic, strong) ZLDProvider *leadingContentViewProvider;
@property (nonatomic, strong) ZLDProvider *trailingContentViewProvider;
@property (nonatomic, strong) ZLDProvider *minimalContentViewProvider;
@property (nonatomic, strong) ZLDProvider *primaryContentViewProvider;
@property (nonatomic, strong) ZLDProvider *secondaryContentViewProvider;
@property (nonatomic, strong) ZLDProvider *actionContentViewProvider;
@property (nonatomic, strong) id clientStorage;
@property (nonatomic, copy) NSString *elementTitle;
@property (nonatomic, copy) NSString *elementBody;
@property (nonatomic, copy) NSString *elementBundleID;
@end

@implementation ZLDElement

+ (void)initialize {
    if (self == [ZLDElement class]) ZLDInstallProtocolDefaults(self);
}

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    const char *types = ZLDProtocolTypesFor(sel);
    ZLDALog(@"[shim] ZLDElement 缺 %@ types=%s", NSStringFromSelector(sel), types ? types : "nil");
    IMP imp = ZLDZeroIMPByName(sel, types);
    return class_addMethod(self, sel, imp, types ? types : "@@:");
}

- (instancetype)init {
    if ((self = [super init])) {
        _elementIdentifier = [[NSUUID UUID] UUIDString];
        _clientIdentifier = [NSUUID UUID];
        _keyColor = [UIColor blackColor];
        _layoutMode = 1;
        _preferredLayoutMode = 2;
        _minSupportedLayoutMode = 0;
        _maxSupportedLayoutMode = 2;
    }
    return self;
}

- (NSUUID *)clientIdentifier {
    if (!_clientIdentifier) _clientIdentifier = [NSUUID UUID];
    return _clientIdentifier;
}

- (NSArray *)contentProviders {
    NSMutableArray *a = [NSMutableArray array];
    for (id p in @[self.primaryContentViewProvider ?: [NSNull null],
                   self.secondaryContentViewProvider ?: [NSNull null],
                   self.leadingContentViewProvider ?: [NSNull null],
                   self.trailingContentViewProvider ?: [NSNull null],
                   self.minimalContentViewProvider ?: [NSNull null],
                   self.actionContentViewProvider ?: [NSNull null]]) {
        if (p != [NSNull null]) [a addObject:p];
    }
    return a;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<ZLDElement %@ client=%@>", self.elementIdentifier, self.clientIdentifier];
}

- (id)elementViewProvider { return self.primaryContentViewProvider; }
- (id)_elementViewProvider { return self.primaryContentViewProvider; }
- (id)viewProvider { return self.primaryContentViewProvider; }
- (UIView *)leadingView { return self.leadingContentViewProvider.view; }
- (UIView *)trailingView { return self.trailingContentViewProvider.view; }
- (UIView *)minimalView { return self.minimalContentViewProvider.view; }
- (UIView *)primaryView { return self.primaryContentViewProvider.view; }
- (id)layoutSpecifyingOverrider { return self; }
- (NSInteger)minimumSupportedLayoutMode { return _minSupportedLayoutMode; }
- (NSInteger)maximumSupportedLayoutMode { return _maxSupportedLayoutMode; }
- (CGFloat)fixedHeightForElementView:(UIView *)v { return 34.0; }
- (NSInteger)layoutModeForElementView:(UIView *)v { return self.layoutMode; }
- (BOOL)elementViewShouldCenterProvidedContent:(UIView *)v { return YES; }
- (BOOL)isMinimalViewIsolatedForElementView:(UIView *)v { return YES; }
- (BOOL)shouldSuppressElementWhileOnCoversheet { return NO; }
- (BOOL)shouldSuppressElementWhilePresentingAppWithBundleId:(id)bid { return NO; }
- (BOOL)shouldSuppressElement:(id)a allowsSuppressionForSystemChromeSuppression:(BOOL)b { return NO; }

// 行为/可见性标记：管理器据此把元素归入 alert/activity 可见队列，否则断言虽注册但不创建 VC、不取视图
- (BOOL)hasActivityBehavior { return YES; }
- (BOOL)hasAlertBehavior { return YES; }
- (BOOL)hasIndicatorBehavior { return NO; }
- (BOOL)presentable { return YES; }
- (BOOL)isAlerting { return YES; }
- (BOOL)isMinimalPresentationPossible { return YES; }
- (BOOL)isInteractiveDismissalEnabled { return YES; }
- (BOOL)canRequestAlertingAssertion { return YES; }
- (BOOL)preventsAutomaticDismissal { return NO; }
- (BOOL)isAutomaticallyInvalidatable { return YES; }
- (NSString *)activityDescription { return self.elementTitle ?: @""; }
- (NSString *)associatedAppBundleIdentifier { return self.elementBundleID; }
- (void)setAlerting:(BOOL)alerting { }
- (void)setAffiliatedWithSessionMonitor:(BOOL)flag { }
- (BOOL)isAffiliatedWithSessionMonitor { return NO; }
- (void)handleElementViewEvent:(id)event {
    ZLDALog(@"[sa] handleElementViewEvent %@", [event class]);
}
- (void)invalidateWithReason:(id)reason layoutModeChangeReason:(NSInteger)modeReason {
    ZLDALog(@"[sa] element invalidate reason=%@ modeReason=%ld", reason, (long)modeReason);
}
- (void)setLayoutMode:(NSInteger)mode reason:(id)reason {
    self.layoutMode = mode;
    ZLDALog(@"[sa] setLayoutMode %ld reason=%@", (long)mode, reason);
}
@end

#pragma mark - 状态

static __weak id sHostObject = nil;
static id sManager = nil;
static id sAssertion = nil;
static ZLDElement *sElement = nil;
static NSTimer *sDismissTimer = nil;

#pragma mark - 入口查找

static id ZLDManagerFromHost(id host);

void ZLDApertureNoteHost(id hostObject) {
    if (!hostObject) return;
    sHostObject = hostObject;
    if (!sManager) {
        id m = ZLDManagerFromHost(hostObject);
        if (m) sManager = m;
    }
}

static NSString *ZLDDescribe(id obj) {
    return obj ? NSStringFromClass([obj class]) : @"nil";
}

static BOOL ZLDHasRegister(id obj) {
    return obj && [obj respondsToSelector:NSSelectorFromString(@"registerElement:")];
}

static id ZLDManagerFromHost(id host) {
    if (!host) return nil;
    NSArray *keys = @[@"_systemApertureManager", @"systemApertureManager",
                      @"_elementManager", @"elementManager", @"_registrar", @"registrar"];
    for (NSString *k in keys) {
        id v = nil;
        @try { v = [host valueForKey:k]; } @catch (__unused NSException *e) {}
        if (v) {
            ZLDALog(@"[sa] host.%@ -> %@", k, ZLDDescribe(v));
            if (ZLDHasRegister(v)) return v;
        }
        Ivar iv = class_getInstanceVariable([host class], k.UTF8String);
        if (iv) {
            id iv2 = object_getIvar(host, iv);
            if (iv2) {
                ZLDALog(@"[sa] host ivar %@ -> %@", k, ZLDDescribe(iv2));
                if (ZLDHasRegister(iv2)) return iv2;
            }
        }
    }
    return nil;
}

static id ZLDSearchVC(id vc, int depth) {
    if (!vc || depth > 6) return nil;
    if ([NSStringFromClass([vc class]) isEqualToString:@"SBSystemApertureViewController"]) return vc;
    for (id child in [vc childViewControllers]) {
        id r = ZLDSearchVC(child, depth + 1);
        if (r) return r;
    }
    id presented = nil;
    @try { presented = [vc presentedViewController]; } @catch (__unused NSException *e) {}
    if (presented) {
        id r = ZLDSearchVC(presented, depth + 1);
        if (r) return r;
    }
    return nil;
}

static id ZLDFindHostLazy(void) {
    id app = [UIApplication sharedApplication];
    id scenes = nil;
    @try { scenes = [app connectedScenes]; } @catch (__unused NSException *e) {}
    for (id scene in scenes) {
        NSArray *wins = nil;
        @try { wins = [scene windows]; } @catch (__unused NSException *e) {}
        for (id w in wins) {
            id root = nil;
            @try { root = [w rootViewController]; } @catch (__unused NSException *e) {}
            id hit = ZLDSearchVC(root, 0);
            if (hit) return hit;
        }
    }
    return nil;
}

static id ZLDResolveManager(void) {
    if (ZLDHasRegister(sManager)) return sManager;

    id host = sHostObject;
    if (!host) {
        host = ZLDFindHostLazy();
        if (host) {
            ZLDALog(@"[sa] 懒查找到宿主 %@", ZLDDescribe(host));
            ZLDApertureNoteHost(host);
        }
    }
    id m = ZLDManagerFromHost(host);
    if (m) { sManager = m; return m; }

    id app = [UIApplication sharedApplication];
    for (NSString *sel in @[@"systemApertureControllerForMainDisplay",
                            @"_systemApertureControllerForMainDisplay",
                            @"systemApertureController"]) {
        id c = ZLDASend0(app, sel);
        if (!c) continue;
        ZLDALog(@"[sa] app.%@ -> %@", sel, ZLDDescribe(c));
        if (ZLDHasRegister(c)) { sManager = c; return c; }
        id mm = ZLDManagerFromHost(c);
        if (mm) { sManager = mm; return mm; }
    }

    NSArray *names = @[@"SBSystemApertureController", @"SAUISystemApertureManager",
                       @"SBSystemApertureManager"];
    for (NSString *n in names) {
        Class c = NSClassFromString(n);
        if (!c) continue;
        for (NSString *sel in @[@"sharedInstance", @"sharedInstanceIfExists", @"sharedManager"]) {
            id inst = ZLDASend0((id)c, sel);
            if (!inst) continue;
            ZLDALog(@"[sa] %@.%@ -> %@", n, sel, ZLDDescribe(inst));
            if (ZLDHasRegister(inst)) { sManager = inst; return inst; }
            id mm = ZLDManagerFromHost(inst);
            if (mm) { sManager = mm; return mm; }
        }
    }

    id scene = ZLDASend0(app, @"_mainDisplayWindowScene");
    if (!scene) scene = ZLDASend0(app, @"activeDisplayWindowScene");
    if (scene) {
        id m2 = ZLDManagerFromHost(scene);
        if (m2) { sManager = m2; return m2; }
    }
    return nil;
}

#pragma mark - 元素构建

static void ZLDFillElement(ZLDElement *el, NSString *title, NSString *message,
                           NSString *bundleID, NSString *appName, UIImage *icon) {
    el.elementTitle = title;
    el.elementBody = message;
    el.elementBundleID = bundleID;
    ZLDProvider *primary = el.primaryContentViewProvider;
    [primary.view applyIcon:icon appName:appName title:title body:message bundleID:bundleID role:1];

    ZLDProvider *minimal = el.minimalContentViewProvider;
    [minimal.view applyIcon:icon appName:appName title:title body:message bundleID:bundleID role:0];

    ZLDProvider *leading = el.leadingContentViewProvider;
    [leading.view applyIcon:icon appName:appName title:title body:message bundleID:bundleID role:2];

    ZLDProvider *trailing = el.trailingContentViewProvider;
    [trailing.view applyIcon:icon appName:appName title:title body:message bundleID:bundleID role:2];

    ZLDProvider *secondary = el.secondaryContentViewProvider;
    [secondary.view applyIcon:icon appName:appName title:title body:message bundleID:bundleID role:1];
}

static ZLDElement *ZLDMakeElement(NSString *title, NSString *message,
                                  NSString *bundleID, NSString *appName, UIImage *icon) {
    ZLDElement *el = [[ZLDElement alloc] init];
    el.elementHost = sHostObject;

    NSInteger style = ZLDAStyle();
    NSInteger mode = (style == 0) ? 2 : ((style == 1) ? 1 : 0);
    el.layoutMode = mode;
    el.preferredLayoutMode = mode;
    el.minSupportedLayoutMode = (style == 2) ? 0 : 1;
    el.maxSupportedLayoutMode = (style == 0) ? 2 : mode;

    ZLDProvider *leading = [[ZLDProvider alloc] init];
    leading.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 30, 22)];
    leading.view.role = 2;

    ZLDProvider *trailing = [[ZLDProvider alloc] init];
    trailing.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 30, 22)];
    trailing.view.role = 2;

    ZLDProvider *minimal = [[ZLDProvider alloc] init];
    minimal.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 24, 22)];
    minimal.view.role = 0;

    ZLDProvider *primary = [[ZLDProvider alloc] init];
    primary.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 220, 34)];
    primary.view.role = 1;

    ZLDProvider *secondary = [[ZLDProvider alloc] init];
    secondary.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 200, 34)];
    secondary.view.role = 1;

    ZLDProvider *action = [[ZLDProvider alloc] init];
    action.view = [[ZLDIslandView alloc] initWithFrame:CGRectMake(0, 0, 30, 22)];
    action.view.role = 2;

    el.leadingContentViewProvider = leading;
    el.trailingContentViewProvider = trailing;
    el.minimalContentViewProvider = minimal;
    el.primaryContentViewProvider = primary;
    el.secondaryContentViewProvider = secondary;
    el.actionContentViewProvider = action;

    ZLDFillElement(el, title, message, bundleID, appName, icon);
    return el;
}

#pragma mark - 对外

BOOL ZLDAperturePresent(NSString *title, NSString *message, NSString *bundleID,
                        NSString *appName, UIImage *icon) {
    if (ZLDALandscapeBlock()) {
        UIInterfaceOrientation o = UIInterfaceOrientationPortrait;
        for (UIScene *s in [[UIApplication sharedApplication] connectedScenes]) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            if (s.activationState != UISceneActivationStateForegroundActive &&
                s.activationState != UISceneActivationStateForegroundInactive) continue;
            o = ((UIWindowScene *)s).interfaceOrientation;
            break;
        }
        if (o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight) {
            ZLDALog(@"[sa] 横屏禁灵动岛, 跳过本次");
            return NO;
        }
    }

    if (sElement) {
        ZLDFillElement(sElement, title, message, bundleID, appName, icon);
        @try {
            if ([sElement respondsToSelector:NSSelectorFromString(@"setLayoutMode:reason:")]) {
                ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(sElement,
                    NSSelectorFromString(@"setLayoutMode:reason:"), (NSInteger)2, @"contentUpdate");
            }
        } @catch (__unused NSException *e) {}
        ZLDALog(@"[sa] 复用元素更新内容");
        return YES;
    }

    id manager = ZLDResolveManager();
    if (!manager) {
        ZLDALog(@"[sa] 找不到 registerElement: 入口 (host=%@)", ZLDDescribe(sHostObject));
        return NO;
    }

    ZLDElement *el = ZLDMakeElement(title, message, bundleID, appName, icon);
    id assertion = nil;
    @try {
        assertion = ((id (*)(id, SEL, id))objc_msgSend)(manager,
            NSSelectorFromString(@"registerElement:"), el);
    } @catch (NSException *ex) {
        ZLDALog(@"[sa] registerElement: 抛异常 %@", ex.reason);
    }

    if (!assertion) {
        ZLDALog(@"[sa] registerElement: 返回 nil (manager=%@)", ZLDDescribe(manager));
        return NO;
    }

    sElement = el;
    sAssertion = assertion;
    ZLDALog(@"[sa] 注册成功 assertion=%@", ZLDDescribe(assertion));

    id mgr = manager;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try {
            id reg = ZLDASend0(mgr, @"registeredElements");
            id vcs = ZLDASend0(mgr, @"orderedElementViewControllers");
            SEL svc = NSSelectorFromString(@"elementViewControllerForElement:");
            id vc = [mgr respondsToSelector:svc]
                ? ((id (*)(id, SEL, id))objc_msgSend)(mgr, svc, el) : nil;
            ZLDALog(@"[probe] 注册元素数=%@ 可见VC数=%@ 本元素VC=%@",
                    reg ? @([reg count]) : @(-1),
                    vcs ? @([vcs count]) : @(-1),
                    ZLDDescribe(vc));
            if (vc) {
                id ev = ZLDASend0(vc, @"_elementView");
                id cv = ZLDASend0(vc, @"_contentView");
                ZLDALog(@"[probe] VC elementView=%@ contentView=%@", ZLDDescribe(ev), ZLDDescribe(cv));
                if ([ev isKindOfClass:[UIView class]]) {
                    UIView *v = (UIView *)ev;
                    ZLDALog(@"[probe] elementView frame=%@ hidden=%d subviews=%ld",
                            NSStringFromCGRect(v.frame), (int)[v isHidden], (long)v.subviews.count);
                }
                if ([cv isKindOfClass:[UIView class]]) {
                    UIView *v = (UIView *)cv;
                    ZLDALog(@"[probe] contentView frame=%@ hidden=%d subviews=%ld",
                            NSStringFromCGRect(v.frame), (int)[v isHidden], (long)v.subviews.count);
                }
            }
        } @catch (NSException *ex) {
            ZLDALog(@"[probe] 诊断异常 %@", ex.reason);
        }
    });

    [sDismissTimer invalidate];
    sDismissTimer = [NSTimer scheduledTimerWithTimeInterval:ZLDADuration()
                                                    repeats:NO
                                                      block:^(NSTimer *t) {
        ZLDApertureDismiss();
    }];
    return YES;
}

void ZLDApertureDismiss(void) {
    [sDismissTimer invalidate];
    sDismissTimer = nil;
    if (sAssertion) {
        @try {
            SEL s = NSSelectorFromString(@"invalidateWithReason:layoutModeChangeReason:");
            if ([sAssertion respondsToSelector:s]) {
                ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(sAssertion, s, @"timeout", 0);
            } else if ([sAssertion respondsToSelector:NSSelectorFromString(@"invalidateWithReason:")]) {
                ((void (*)(id, SEL, id))objc_msgSend)(sAssertion,
                    NSSelectorFromString(@"invalidateWithReason:"), @"timeout");
            } else {
                ZLDALog(@"[sa] assertion 无 invalidate 方法: %@", ZLDDescribe(sAssertion));
            }
        } @catch (NSException *ex) {
            ZLDALog(@"[sa] invalidate 异常 %@", ex.reason);
        }
    }
    sAssertion = nil;
    sElement = nil;
}

NSString *ZLDApertureProbeText(void) {
    NSMutableString *s = [NSMutableString string];
    [s appendString:@"\n----- 灵动岛注册入口 -----\n"];
    [s appendFormat:@"宿主: %@\n", ZLDDescribe(sHostObject)];
    [s appendFormat:@"管理器: %@\n", ZLDDescribe(sManager)];
    NSArray *cands = @[@"registerElement:", @"registerElement:withReason:", @"addElement:",
                       @"registeredElements", @"invalidateWithReason:", @"unregisterElement:"];
    for (NSString *c in cands) {
        [s appendFormat:@"  %@ : %@\n", c,
         (sManager && [sManager respondsToSelector:NSSelectorFromString(c)]) ? @"YES" : @"NO"];
    }
    if (sManager) {
        unsigned int n = 0;
        Method *m = class_copyMethodList([sManager class], &n);
        [s appendString:@"  方法清单: "];
        for (unsigned int i = 0; i < n; i++) [s appendFormat:@"%@ ", NSStringFromSelector(method_getName(m[i]))];
        free(m);
        [s appendString:@"\n"];
    }
    [s appendFormat:@"assertion: %@\n", ZLDDescribe(sAssertion)];
    return s;
}
