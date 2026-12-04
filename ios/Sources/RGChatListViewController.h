#import <UIKit/UIKit.h>

// The chat list (app 0.0.1): live, polled every 3 s while shown (the
// server answers 204 when nothing changed), more chats while scrolling,
// pull to refresh, Log Out.
@interface RGChatListViewController : UITableViewController <UIActionSheetDelegate>
@end
