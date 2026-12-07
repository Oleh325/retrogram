#import <UIKit/UIKit.h>
#import "RGMessageCell.h"

// A chat (app 0.1.0): its newest messages, live (polled every 2 s while
// open; the server answers 204 when nothing changed), older ones while
// scrolling up, and a send bar that rides on the keyboard.
@interface RGChatViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, RGMessageCellDelegate, UIActionSheetDelegate, UIGestureRecognizerDelegate>
// A chat row of /api/v1/chats (id, title, color, saved).
- (id)initWithChat:(NSDictionary *)chat;
// Opens with a "Forward message" strip (0.4.1): sending forwards these.
// Forgets the chats kept in memory (at log out).
+ (void)clearCache;
// Forgets only the rows kept in memory (a theme change: they hold its colors).
+ (void)clearMemory;
// Opens at this message once loaded (0.5.5: search results, t.me posts).
- (void)openAt:(long long)messageId;
- (void)startForwardFrom:(long long)chatId ids:(NSString *)ids line:(NSString *)line;
@end
