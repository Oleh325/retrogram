#import <UIKit/UIKit.h>

// "Forward to..." (app 0.4.1): the chats a forward can go to
// (/api/v1/forward-targets: only those we can post in), as chat list rows.
// Picking one calls onPick with its row (then the chat opens with a
// "Forward message" strip, where a comment can be added); Cancel closes.
@interface RGForwardViewController : UITableViewController
@property (nonatomic, copy) void (^onPick)(NSDictionary *chat);
@end
