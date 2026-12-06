#import <UIKit/UIKit.h>

// The menu (app 0.5.5): the website's sidebar, sliding in from the left
// over the chat list: your profile (photo, name, @username, phone), Log Out
// and the version at the bottom. A tap on the dimmed rest, or a swipe to
// the left, closes it.
@interface RGSidebar : UIView <UIActionSheetDelegate>
+ (void)showIn:(UIView *)container;
// The ☰ button's picture: the website's three rounded white bars.
+ (UIImage *)burgerImage;
@end
