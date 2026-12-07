#import <UIKit/UIKit.h>

// A forum group's topics (app 0.7.5, the website's topic list): live,
// polled every 3 s while shown, with each topic's last message, unread
// count, @ and ♥, pinned first. A topic opens as a chat of its own.
@interface RGTopicsViewController : UITableViewController
- (id)initWithChat:(NSDictionary *)chat;   // a chat row of /api/v1/chats
@end
