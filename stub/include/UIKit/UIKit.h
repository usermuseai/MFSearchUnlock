// Minimal self-written declarations for cross-compiling on Linux.
#ifndef MF_STUB_UIKIT_H
#define MF_STUB_UIKIT_H
#import <Foundation/Foundation.h>

@class UIView, UIViewController, UIWindow, UIColor;
typedef NSInteger UIAlertControllerStyle;
enum { UIAlertControllerStyleActionSheet = 0, UIAlertControllerStyleAlert = 1 };
typedef NSInteger UIAlertActionStyle;
enum { UIAlertActionStyleDefault = 0, UIAlertActionStyleCancel = 1,
       UIAlertActionStyleDestructive = 2 };

extern NSString *const UITextFieldTextDidChangeNotification;
extern NSString *const UIApplicationDidEnterBackgroundNotification;
extern NSString *const UIApplicationDidFinishLaunchingNotification;

@interface UIResponder : NSObject
- (BOOL)resignFirstResponder;
@end
@class UIWindow;
@interface UIView : UIResponder
@property (readonly, strong) UIWindow *window;
@property (readonly, strong) NSArray<UIView *> *subviews;
@property (readonly, strong) UIView *superview;
@end
@interface UIWindow : UIView
@property (readonly) BOOL isKeyWindow;
@property (strong) UIViewController *rootViewController;
@end
@interface UIScene : NSObject
@end
@interface UIWindowScene : UIScene
@property (readonly, strong) NSArray<UIWindow *> *windows;
@end
@interface UIApplication : UIResponder
@property (class, readonly, strong) UIApplication *sharedApplication;
@property (readonly, strong) NSSet<UIScene *> *connectedScenes;
@property (readonly, strong) NSArray<UIWindow *> *windows;
@end
@interface UIViewController : UIResponder
@property (readonly, strong) UIViewController *presentedViewController;
@property (readonly, strong) NSArray<UIViewController *> *childViewControllers;
@property (strong) UIView *view;
- (void)presentViewController:(UIViewController *)vc animated:(BOOL)flag
                   completion:(void (^)(void))completion;
@end
@interface UINavigationController : UIViewController
@property (readonly, strong) NSArray<UIViewController *> *viewControllers;
@end
@interface UITableView : UIView
- (void)reloadData;
@end
@interface UITextField : UIView
@property (strong) NSString *text;
@property (strong) NSString *placeholder;
@property (assign) BOOL secureTextEntry;
@end
@class UISearchBar;
@protocol UISearchBarDelegate <NSObject>
@optional
- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar;
@end
@interface UISearchBar : UIView
@property (strong) NSString *text;
@property (assign) id delegate;
@end
@interface UIAlertAction : NSObject
+ (id)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style
              handler:(void (^)(UIAlertAction *action))handler;
@end
@interface UIAlertController : UIViewController
@property (readonly, strong) NSArray<UITextField *> *textFields;
+ (id)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                preferredStyle:(UIAlertControllerStyle)style;
- (void)addAction:(UIAlertAction *)action;
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *))handler;
@end
#endif
