#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// MFSearchUnlock v4 — companion dylib for MFcookieodd (密友独立版).
// Type the unlock password in WeChat's home search bar to reveal hidden
// friends, like the old MiYou. Does NOT hook the main session list,
// its cells, or its data source. It only:
//   1. watches home search text via NewMainFrameViewController's
//      mmSearchBarTextDidChange: (the entry old MiYou hooked; v2's
//      UITextField notification never fired for WeChat home search),
//      with UISearchBar/MMUISearchBar setText: + notification fallbacks.
//      v4: hooks install only after app launch finishes (v3 installed
//      them synchronously in +load/constructor and its load-proof
//      alert never appeared); the proof alert is independent of
//      hook-install success,
//   2. flips MFcookieodd's own enableHideMode config flag at runtime,
//   3. asks the main frame to reload so revealed sessions actually show.
// A diagnostic alert reports each step so one screenshot locates failures.

static NSString *const kPasswordKey = @"MFSearchUnlock.password";
static NSString *const kLoadCountKey = @"MFSearchUnlock.loadCountV4";
static BOOL gWeUnlocked = NO;          // we flipped enableHideMode off
static NSString *gPendingCommand = nil;
static NSUInteger gCommandGen = 0;
static NSString *gLastHandledText = nil;
static NSTimeInterval gLastHandledAt = 0;
static NSString *gListenerPath = @"待重试（启动完成后再安装）";
static BOOL gInstallAttempted = NO;
static BOOL gProofScheduled = NO;

static UIWindow *MFWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if (w.isKeyWindow) return w;
        }
    }
    return UIApplication.sharedApplication.windows.firstObject;
}
static UIViewController *MFTopVC(void) {
    UIViewController *vc = MFWindow().rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}
static void MFAlertRetry(NSString *title, NSString *msg, int attempts) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *vc = MFTopVC();
        if (!vc || !vc.view.window) {
            if (attempts > 0)
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ MFAlertRetry(title, msg, attempts - 1); });
            return;
        }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
            message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"知道了"
            style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
    });
}
static void MFAlert(NSString *title, NSString *msg) { MFAlertRetry(title, msg, 20); }
static NSString *MFPassword(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:kPasswordKey];
}

// ---------- locate MFcookieodd config object at runtime ----------
// Its class name is obfuscated, so match by capability: a class whose
// +sharedConfig instance responds to the config selectors seen in the
// original binary (enableHideMode / tempViewTriggerType / load+saveConfig).
static id MFFindConfig(NSString **outClassName) {
    @try {
        int count = objc_getClassList(NULL, 0);
        if (count <= 0) return nil;
        Class *classes = (Class *)malloc(sizeof(Class) * count);
        count = objc_getClassList(classes, count);
        id found = nil;
        for (int i = 0; i < count && !found; i++) {
            Class cls = classes[i];
            @try {
                if (![cls respondsToSelector:@selector(sharedConfig)]) continue;
                id cfg = [cls performSelector:@selector(sharedConfig)];
                if (!cfg) continue;
                if ([cfg respondsToSelector:@selector(enableHideMode)] &&
                    [cfg respondsToSelector:@selector(setEnableHideMode:)] &&
                    [cfg respondsToSelector:@selector(tempViewTriggerType)] &&
                    [cfg respondsToSelector:@selector(loadConfig)] &&
                    [cfg respondsToSelector:@selector(saveConfig)]) {
                    found = cfg;
                    if (outClassName) *outClassName = NSStringFromClass(cls);
                }
            } @catch (__unused NSException *e) {}
        }
        free(classes);
        return found;
    } @catch (__unused NSException *e) { return nil; }
}
static BOOL MFGetBool(id obj, SEL sel) {
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig) return NO;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = obj; inv.selector = sel;
        [inv invoke];
        BOOL v = NO; [inv getReturnValue:&v];
        return v;
    } @catch (__unused NSException *e) { return NO; }
}
static void MFSetBool(id obj, SEL sel, BOOL v) {
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig) return;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = obj; inv.selector = sel;
        [inv setArgument:&v atIndex:2];
        [inv invoke];
    } @catch (__unused NSException *e) {}
}

// ---------- find main frame VC and reload its list ----------
static UIViewController *MFFindMainVC(UIViewController *vc) {
    if (!vc) return nil;
    NSString *name = NSStringFromClass(vc.class);
    if ([name containsString:@"MainFrameViewController"]) return vc;
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *r = MFFindMainVC(child);
        if (r) return r;
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        for (UIViewController *child in ((UINavigationController *)vc).viewControllers) {
            UIViewController *r = MFFindMainVC(child);
            if (r) return r;
        }
    }
    return nil;
}
static UITableView *MFFindTable(UIView *v) {
    if ([v isKindOfClass:UITableView.class]) return (UITableView *)v;
    for (UIView *sub in v.subviews) {
        UITableView *t = MFFindTable(sub);
        if (t) return t;
    }
    return nil;
}
static BOOL MFReloadMainList(void) {
    UIViewController *main = MFFindMainVC(MFWindow().rootViewController);
    if (!main) return NO;
    BOOL did = NO;
    @try {
        // Guarded refresh entry points seen in WeChat/MFcookieodd strings.
        NSArray<NSString *> *sels = @[@"onMainSessionReload", @"reloadSessionList",
                                      @"refreshSessionList", @"reloadData"];
        NSMutableArray *targets = [NSMutableArray arrayWithObject:main];
        @try {
            id logic = [main valueForKey:@"m_mainFrameLogicController"];
            if (logic) [targets addObject:logic];
        } @catch (__unused NSException *e) {}
        for (id target in targets) {
            for (NSString *s in sels) {
                SEL sel = NSSelectorFromString(s);
                if ([target respondsToSelector:sel]) {
                    @try { [target performSelector:sel]; did = YES; }
                    @catch (__unused NSException *e) {}
                }
            }
        }
        UITableView *table = MFFindTable(main.view);
        if (table) { [table reloadData]; did = YES; }
    } @catch (__unused NSException *e) {}
    return did;
}

// ---------- unlock ----------
static void MFUnlock(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *clsName = nil;
        id cfg = MFFindConfig(&clsName);
        NSString *cfgLine, *flagLine;
        if (cfg) {
            BOOL before = MFGetBool(cfg, @selector(enableHideMode));
            MFSetBool(cfg, @selector(setEnableHideMode:), NO);
            BOOL after = MFGetBool(cfg, @selector(enableHideMode));
            if (before && !after) gWeUnlocked = YES;
            cfgLine = [NSString stringWithFormat:@"配置类: %@", clsName ?: @"?"];
            flagLine = [NSString stringWithFormat:@"隐藏开关: %@ -> %@",
                        before ? @"开" : @"关", after ? @"开" : @"关"];
        } else {
            cfgLine = @"配置类: 未找到";
            flagLine = @"隐藏开关: 未切换";
        }
        BOOL reloaded = MFReloadMainList();
        MFAlert(@"密友搜索解锁 v4",
            [NSString stringWithFormat:@"%@\n%@\n主页刷新: %@\n监听路径: %@",
                cfgLine, flagLine, reloaded ? @"已reload" : @"未找到主页",
                gListenerPath]);
    });
}
// Re-hide when leaving WeChat, mirroring MFcookieodd's own behaviour.
// Only restores if this companion was the one that flipped the flag.
static void MFRehide(void) {
    if (!gWeUnlocked) return;
    gWeUnlocked = NO;
    @try {
        id cfg = MFFindConfig(NULL);
        if (cfg) MFSetBool(cfg, @selector(setEnableHideMode:), YES);
    } @catch (__unused NSException *e) {}
}

// ---------- search text handling (shared by all listener paths) ----------
// Returns YES when the text was our command/password (caller suppresses
// the original search handling); NO for ordinary search text.
static void MFClearSearchObj(id obj) {
    @try {
        if ([obj respondsToSelector:@selector(setText:)])
            [obj performSelector:@selector(setText:) withObject:@""];
        if ([obj isKindOfClass:UISearchBar.class]) {
            id delegate = ((UISearchBar *)obj).delegate;
            if ([delegate respondsToSelector:@selector(searchBarCancelButtonClicked:)])
                [delegate searchBarCancelButtonClicked:obj];
        }
        if ([obj respondsToSelector:@selector(resignFirstResponder)])
            [obj performSelector:@selector(resignFirstResponder)];
    } @catch (__unused NSException *e) {}
}
static BOOL MFHandleSearchText(NSString *text, id searchObj) {
    @try {
        if (![text isKindOfClass:NSString.class] || !text.length) return NO;
        NSString *prefix = @"改密友密码=";
        BOOL isCommand = [text hasPrefix:prefix] && text.length > prefix.length;
        NSString *password = MFPassword();
        BOOL isPassword = password.length && [text isEqualToString:password];
        if (!isCommand && !isPassword) return NO;
        // Multiple listener paths may report the same text; handle once.
        extern double CFAbsoluteTimeGetCurrent(void);
        NSTimeInterval now = CFAbsoluteTimeGetCurrent();
        if ([text isEqualToString:gLastHandledText] && now - gLastHandledAt < 1.5)
            return YES;
        gLastHandledText = [text copy];
        gLastHandledAt = now;
        if (isCommand) {
            // Debounced so the user can finish typing the new password.
            gPendingCommand = [text substringFromIndex:prefix.length];
            NSUInteger gen = ++gCommandGen;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (gen != gCommandGen || !gPendingCommand.length) return;
                [NSUserDefaults.standardUserDefaults setObject:gPendingCommand
                                                        forKey:kPasswordKey];
                gPendingCommand = nil;
                MFAlert(@"密友搜索解锁 v4",
                        @"解锁密码已更新。之后在主页搜索框输入新密码即可解锁。");
            });
            return YES;
        }
        MFClearSearchObj(searchObj);
        // Let the search UI dismiss before flipping + reloading.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ MFUnlock(); });
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}

// ---------- runtime swizzling ----------
// Declared here because the stub runtime header only has objc_getClassList.
typedef struct objc_method *MFMethod;
typedef void (*MFIMP)(id, SEL, id);
extern Class objc_getClass(const char *name);
extern MFMethod class_getInstanceMethod(Class cls, SEL name);
extern MFIMP method_getImplementation(MFMethod m);
extern const char *method_getTypeEncoding(MFMethod m);
extern MFIMP class_replaceMethod(Class cls, SEL name, MFIMP imp, const char *types);

static BOOL MFSwizzle(Class cls, SEL sel, MFIMP newIMP, MFIMP *outOrig) {
    @try {
        if (!cls) return NO;
        MFMethod m = class_getInstanceMethod(cls, sel);
        if (!m) return NO;
        *outOrig = method_getImplementation(m);
        if (!*outOrig) return NO;
        class_replaceMethod(cls, sel, newIMP, method_getTypeEncoding(m));
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}

// Primary path: WeChat home search callback, the same entry old MiYou
// hooked (NewMainFrameViewController mmSearchBarTextDidChange:).
static MFIMP gOrigMMSearch = NULL;
static void MFHookMMSearch(id self, SEL _cmd, id searchBar) {
    BOOL matched = NO;
    @try {
        id text = nil;
        if ([searchBar respondsToSelector:@selector(text)])
            text = [searchBar performSelector:@selector(text)];
        matched = MFHandleSearchText(text, searchBar);
    } @catch (__unused NSException *e) {}
    if (!matched && gOrigMMSearch) gOrigMMSearch(self, _cmd, searchBar);
}
// Fallback paths: search-bar setText:. Original runs first so typing
// display is untouched; matching then clears/unlocks as needed.
static MFIMP gOrigBarSetText = NULL;
static void MFHookBarSetText(id self, SEL _cmd, id text) {
    if (gOrigBarSetText) gOrigBarSetText(self, _cmd, text);
    MFHandleSearchText(text, self);
}
static MFIMP gOrigMMBarSetText = NULL;
static void MFHookMMBarSetText(id self, SEL _cmd, id text) {
    if (gOrigMMBarSetText) gOrigMMBarSetText(self, _cmd, text);
    MFHandleSearchText(text, self);
}

static BOOL gInstalledMain = NO, gInstalledBar = NO, gInstalledMMBar = NO;
// Called only after UIApplicationDidFinishLaunching (plus a late
// fallback timer). Never from +load/constructor: v3 swizzled WeChat
// and UIKit classes synchronously during dyld load, before the
// load-proof alert was even scheduled, and that alert never showed.
// Each swizzle is isolated so one failure cannot block the others
// or the proof alert.
static void MFInstallHooks(void) {
    gInstallAttempted = YES;
    if (!gInstalledMain) {
        @try {
            gInstalledMain = MFSwizzle(objc_getClass("NewMainFrameViewController"),
                @selector(mmSearchBarTextDidChange:),
                (MFIMP)MFHookMMSearch, &gOrigMMSearch);
        } @catch (__unused NSException *e) {}
    }
    if (!gInstalledBar) {
        @try {
            gInstalledBar = MFSwizzle(UISearchBar.class, @selector(setText:),
                (MFIMP)MFHookBarSetText, &gOrigBarSetText);
        } @catch (__unused NSException *e) {}
    }
    if (!gInstalledMMBar) {
        @try {
            Class mmBar = objc_getClass("MMUISearchBar");
            if (mmBar && mmBar != UISearchBar.class)
                gInstalledMMBar = MFSwizzle(mmBar, @selector(setText:),
                    (MFIMP)MFHookMMBarSetText, &gOrigMMBarSetText);
        } @catch (__unused NSException *e) {}
    }
    gListenerPath = gInstalledMain
        ? @"已装上：主页搜索回调(mmSearchBarTextDidChange:)+兜底"
        : (gInstalledMMBar ? @"已装上：MMUISearchBar setText:+兜底"
           : (gInstalledBar ? @"已装上：UISearchBar setText:+兜底"
                            : @"未装上：仅文本框通知兜底"));
}

static void MFSearchUnlockInit(void);
static void MFShowLoadProof(int attempts);
static void MFScheduleProof(NSTimeInterval delay) {
    if (gProofScheduled) return;
    gProofScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ MFShowLoadProof(20); });
}
@interface MFSearchUnlockObserver : NSObject
@end
@implementation MFSearchUnlockObserver
+ (void)load { MFSearchUnlockInit(); }
- (void)textChanged:(NSNotification *)note {
    @try {
        UITextField *field = note.object;
        if (![field isKindOfClass:UITextField.class]) return;
        if (field.secureTextEntry) return; // our own setup alert field
        // Notification fallback (v2's only path; WeChat home search
        // does not use it, but other search fields might).
        if (MFHandleSearchText(field.text ?: @"", field)) {
            field.text = @"";
            [field resignFirstResponder];
        }
    } @catch (__unused NSException *e) {}
}
- (void)didEnterBackground:(NSNotification *)note { MFRehide(); }
- (void)didFinishLaunching:(NSNotification *)note {
    // App is up: now it is safe to touch WeChat/UIKit classes.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ MFInstallHooks(); });
    // Retry once in case WeChat classes register late.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ MFInstallHooks(); });
    // Proof alert ~2s after launch, independent of install result.
    MFScheduleProof(2);
}
@end

static void MFShowLoadProof(int attempts) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSInteger shown = [ud integerForKey:kLoadCountKey];
    BOOL needPassword = !MFPassword().length;
    if (!needPassword && shown >= 3) return;
    UIViewController *vc = MFTopVC();
    if (!vc || !vc.view.window || vc.presentedViewController) {
        if (attempts > 0)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ MFShowLoadProof(attempts - 1); });
        return;
    }
    [ud setInteger:shown + 1 forKey:kLoadCountKey];
    NSString *base = needPassword
        ? @"MFSearchUnlock v4 已加载。设置解锁密码后，在微信主页搜索框输入密码即可解锁显示密友。改密码：在搜索框输入 改密友密码=新密码，停顿1秒多自动生效。"
        : @"MFSearchUnlock v4 已加载。在主页搜索框输入解锁密码即可解锁显示密友。";
    NSString *msg = [NSString stringWithFormat:@"%@\n监听路径: %@", base, gListenerPath];
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:@"密友搜索解锁 v4"
        message:msg
        preferredStyle:UIAlertControllerStyleAlert];
    if (needPassword) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"解锁密码";
            tf.secureTextEntry = YES;
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"保存"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                NSString *pw = a.textFields.firstObject.text;
                if (pw.length)
                    [NSUserDefaults.standardUserDefaults setObject:pw forKey:kPasswordKey];
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"稍后再说"
            style:UIAlertActionStyleCancel handler:nil]];
    } else {
        [a addAction:[UIAlertAction actionWithTitle:@"知道了"
            style:UIAlertActionStyleDefault handler:nil]];
    }
    [vc presentViewController:a animated:YES completion:nil];
}

static MFSearchUnlockObserver *gObserver = nil;
static void MFSearchUnlockInit(void) {
    @autoreleasepool {
        if (gObserver) return;
        gObserver = [MFSearchUnlockObserver new];
        // v2 baseline: only register observers here. Do NOT touch any
        // WeChat/UIKit class in +load/constructor (v3 did, and its
        // load-proof alert regressed). Hooks install after
        // UIApplicationDidFinishLaunching; see didFinishLaunching:.
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:gObserver selector:@selector(textChanged:)
                   name:UITextFieldTextDidChangeNotification object:nil];
        [nc addObserver:gObserver selector:@selector(didEnterBackground:)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
        [nc addObserver:gObserver selector:@selector(didFinishLaunching:)
                   name:UIApplicationDidFinishLaunchingNotification object:nil];
        // Fallbacks in case injection happens after launch already
        // finished (notification missed): install + proof anyway.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!gInstallAttempted) MFInstallHooks();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ MFScheduleProof(0); });
    }
}
__attribute__((constructor))
static void MFSearchUnlockCtor(void) { MFSearchUnlockInit(); }
