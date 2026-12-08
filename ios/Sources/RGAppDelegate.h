#import <UIKit/UIKit.h>

@interface RGAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
- (void)showChats;
- (void)restyle;   // after a theme change: the screens again, on Settings
- (void)showLogin:(NSDictionary *)state; // nil: asks the server for it
// Clear cache (1.1.18): kept chats, pictures, media and sticker lists go
// (they load from the server again). Returns the bytes freed.
- (unsigned long long)clearKept;
@end
