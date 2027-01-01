#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// MFSearchUnlock v2 — companion dylib for MFcookieodd (密友独立版).
// Type the unlock password in WeChat's home search bar to reveal hidden
// friends, like the old MiYou. Does NOT hook the main session list,
// its cells, or its data source. It only:
//   1. watches search-field text changes via notification,
//   2. flips MFcookieodd's own enableHideMode config flag at runtime,
//   3. asks the main frame to reload so revealed sessions actually show.
// A diagnostic alert reports each step so one screenshot locates failures.

static NSString *const kPasswordKey = @"MFSearchUnlock.password";
static NSString *const kLoadCountKey = @"MFSearchUnlock.loadCount";
static BOOL gWeUnlocked = NO;          // we flipped enableHideMode off
static NSTimer *gCommandTimer = nil;
static NSString *gPendingCommand = nil;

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
        MFAlert(@"密友搜索解锁 v2",
            [NSString stringWithFormat:@"%@\n%@\n主页刷新: %@",
                cfgLine, flagLine, reloaded ? @"已reload" : @"未找到主页"]);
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

// ---------- search field watching ----------
static UISearchBar *MFSearchBarOf(UITextField *field) {
    UIView *v = field;
    while (v) {
        if ([v isKindOfClass:UISearchBar.class]) return (UISearchBar *)v;
        v = v.superview;
    }
    return nil;
}
static void MFClearSearch(UITextField *field, UISearchBar *bar) {
    @try {
        if (bar) {
            bar.text = @"";
            id delegate = bar.delegate;
            if ([delegate respondsToSelector:@selector(searchBarCancelButtonClicked:)])
                [delegate searchBarCancelButtonClicked:bar];
        }
        field.text = @"";
        [field resignFirstResponder];
    } @catch (__unused NSException *e) {}
}

static void MFSearchUnlockInit(void);
@interface MFSearchUnlockObserver : NSObject
@end
@implementation MFSearchUnlockObserver
+ (void)load { MFSearchUnlockInit(); }
- (void)textChanged:(NSNotification *)note {
    @try {
        UITextField *field = note.object;
        if (![field isKindOfClass:UITextField.class]) return;
        if (field.secureTextEntry) return; // our own setup alert field
        // v2: no search-bar-type guard. WeChat's home search may be a
        // custom view/controller, so match purely on text content:
        // the change-password prefix or an exact password match.
        // Ordinary typing has zero side effects.
        UISearchBar *bar = MFSearchBarOf(field);
        NSString *text = field.text ?: @"";

        // Password change command: 改密友密码=新密码 (debounced, so the
        // user can finish typing before it applies).
        NSString *prefix = @"改密友密码=";
        if ([text hasPrefix:prefix] && text.length > prefix.length) {
            gPendingCommand = [text substringFromIndex:prefix.length];
            [gCommandTimer invalidate];
            gCommandTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                target:self selector:@selector(applyCommand)
                userInfo:nil repeats:NO];
            return;
        }
        NSString *password = MFPassword();
        if (password.length && [text isEqualToString:password]) {
            MFClearSearch(field, bar);
            // Let the search UI dismiss before flipping + reloading.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ MFUnlock(); });
        }
    } @catch (__unused NSException *e) {}
}
- (void)applyCommand {
    @try {
        if (gPendingCommand.length) {
            [NSUserDefaults.standardUserDefaults setObject:gPendingCommand
                                                    forKey:kPasswordKey];
            gPendingCommand = nil;
            MFAlert(@"密友搜索解锁 v2", @"解锁密码已更新。之后在主页搜索框输入新密码即可解锁。");
        }
    } @catch (__unused NSException *e) {}
}
- (void)didEnterBackground:(NSNotification *)note { MFRehide(); }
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
    NSString *msg = needPassword
        ? @"MFSearchUnlock v2 已加载。设置解锁密码后，在微信主页搜索框输入密码即可解锁显示密友。改密码：在搜索框输入 改密友密码=新密码，停顿1秒多自动生效。"
        : @"MFSearchUnlock v2 已加载。在主页搜索框输入解锁密码即可解锁显示密友。";
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:@"密友搜索解锁 v2"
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
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:gObserver selector:@selector(textChanged:)
                   name:UITextFieldTextDidChangeNotification object:nil];
        [nc addObserver:gObserver selector:@selector(didEnterBackground:)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
        // Load proof ~2s after launch (first 3 launches, or until a
        // password is set) so the user can tell "not loaded" apart
        // from "listener did not fire".
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ MFShowLoadProof(20); });
    }
}
__attribute__((constructor))
static void MFSearchUnlockCtor(void) { MFSearchUnlockInit(); }
