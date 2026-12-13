#import <UIKit/UIKit.h>

// 1.10.7: who read our message in a group, and when (the message menu's
// Seen By; Telegram tells it for recent messages in small groups):
// GET /api/v1/chat/:id/msg/:mid/viewers. A tap opens the person.
@interface RGViewersViewController : UITableViewController
- (id)initWithChat:(long long)chatId message:(long long)messageId;
// 1.11.0: Who Reacted: the people and their reaction (an emoji picture
// at the right), 50 at a time (/msg/:mid/reactors).
- (id)initReactorsInChat:(long long)chatId message:(long long)messageId;
@end
