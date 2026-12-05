#import <UIKit/UIKit.h>
#import "RGMessageCell.h"

// A chat (app 0.1.0): its newest messages, live (polled every 2 s while
// open; the server answers 204 when nothing changed), older ones while
// scrolling up, and a send bar that rides on the keyboard.
@interface RGChatViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, RGMessageCellDelegate>
// A chat row of /api/v1/chats (id, title, color, saved).
- (id)initWithChat:(NSDictionary *)chat;
@end
