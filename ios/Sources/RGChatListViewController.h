#import <UIKit/UIKit.h>

// The chat list (app 0.0.1): live, polled every 3 s while shown (the
// server answers 204 when nothing changed), more chats while scrolling,
// pull to refresh. 0.5.5: search (chats, then messages in all chats) and
// the menu button.
// 0.7.5: folder tabs, Archived Chats (a row on top, or in the menu when
// hidden), and holding a chat for Pin / Archive / Add to folder.
@interface RGChatListViewController : UITableViewController <UISearchDisplayDelegate, UIActionSheetDelegate>
- (id)initArchive:(BOOL)archive;   // YES: the archived chats
+ (BOOL)archiveHidden;
@end
