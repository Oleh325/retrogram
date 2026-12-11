#import <UIKit/UIKit.h>

// A chat's scheduled messages (app 0.9.8, the website's /chat/:id/scheduled):
// each drawn as its bubble (photos, videos, albums as in the chat), dated
// by when it will be sent, with Send Now and Delete under it. From "N
// scheduled messages" above the message box; it closes when none are left.
@interface RGScheduledViewController : UITableViewController
- (id)initWithChat:(long long)chatId;
@property (nonatomic, copy) void (^onChange)(NSInteger left);   // how many wait still
// 1.2.0: the chat's pinned messages instead (the pin icon on the pinned
// bar, the website's /chat/:id/pinned), each with Go to Message under it,
// which goes back to the chat at it (onGoTo).
- (id)initPinnedInChat:(long long)chatId;
- (id)initPinnedInChat:(long long)chatId thread:(NSString *)thread;   // (1.9.1: a topic's pins)
@property (nonatomic, copy) void (^onGoTo)(long long messageId);
@end
