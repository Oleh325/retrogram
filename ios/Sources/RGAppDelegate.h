#import <UIKit/UIKit.h>

@interface RGAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
- (void)showChats;
- (void)restyle;   // after a theme change: the screens again, on Settings
- (void)showLogin:(NSDictionary *)state; // nil: asks the server for it
@end
