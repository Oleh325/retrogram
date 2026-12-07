#import <UIKit/UIKit.h>

// The menu (app 0.5.5): the website's sidebar, sliding in from the left
// over the chat list: your profile (photo, name, @username, phone; a tap
// opens Settings), New Group, New Channel, Settings (0.6.2), Log Out and
// the version at the bottom. A tap on the dimmed rest, or a swipe to
// the left, closes it.
@interface RGSidebar : UIView <UIActionSheetDelegate>
+ (void)showIn:(UIView *)container nav:(UINavigationController *)nav;
// The ☰ button's picture: the website's three rounded white bars.
+ (UIImage *)burgerImage;
@end
