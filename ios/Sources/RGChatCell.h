#import <UIKit/UIKit.h>

// A chat list row: avatar, name, time with ticks, two lines of preview,
// unread badge (gray when muted), @ / pin. Drawn with plain views, no
// shadows or transparency (scrolling on the 4S).
// A chat row's height.
#define kRGChatRowHeight 72
#define kRGSearchRowHeight 56   // 1.13.2: search's chats (`compact` rows): a smaller picture, one line

@interface RGChatCell : UITableViewCell
- (void)showChat:(NSDictionary *)chat;
@end
