#import <UIKit/UIKit.h>

// A forum group's topics (app 0.7.5, the website's topic list): live,
// polled every 3 s while shown, with each topic's last message, unread
// count, @ and ♥, pinned first. A topic opens as a chat of its own.
@interface RGTopicsViewController : UITableViewController
- (id)initWithChat:(NSDictionary *)chat;   // a chat row of /api/v1/chats
// 1.4.3: the topic lists of these forums (chat ids, at most 3) and their
// first topics' newest messages, kept (RGCache) so they open at once.
+ (void)preloadForums:(NSArray *)chatIds;
@end
