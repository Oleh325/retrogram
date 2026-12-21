#import <UIKit/UIKit.h>

@interface RGAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
- (void)showChats;
- (void)restyle;   // after a theme change: the screens again, on Settings
- (void)restyleShowing:(UIViewController *)screen;   // (1.19.0) and this one over Settings
- (void)showLogin:(NSDictionary *)state; // nil: asks the server for it
- (void)sessionLost;   // 1.14.1: a 401: logged out only if /api/v1/state says so
// Clear cache (1.1.18): kept chats, pictures, media and sticker lists go
// (they load from the server again). Returns the bytes freed.
- (unsigned long long)clearKept;
// Several accounts (1.10.0, RGAccounts).
- (void)addAccount;
- (void)switchToAccount:(NSString *)key;
- (void)cancelAdding;                       // the login screen's Cancel: back to another account
- (void)loggedOut:(NSDictionary *)state;    // after /logout: another account, else the login screen
- (void)noteState:(NSDictionary *)state;    // a /state answer: the profile kept; the same Telegram account twice goes

@end
