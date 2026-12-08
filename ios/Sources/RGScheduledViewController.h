#import <UIKit/UIKit.h>

// A chat's scheduled messages (app 0.9.8, the website's /chat/:id/scheduled):
// each drawn as its bubble (photos, videos, albums as in the chat), dated
// by when it will be sent, with Send Now and Delete under it. From "N
// scheduled messages" above the message box; it closes when none are left.
@interface RGScheduledViewController : UITableViewController
- (id)initWithChat:(long long)chatId;
@property (nonatomic, copy) void (^onChange)(NSInteger left);   // how many wait still
@end
