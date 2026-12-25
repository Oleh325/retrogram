#import <UIKit/UIKit.h>

// A chat's info (app 0.9.8, the website's /chat/:id/info): a person's
// picture, name, status, phone, @username and bio, with Send Message,
// Notifications, Add / Edit / Delete Contact, Share Contact and Block; a
// group's or channel's description, link (Share Link) and members. Both
// list the shared photos and videos, voice messages, files and links
// (RGSharedViewController). From GET /api/v1/chat/:id/info.
@interface RGInfoViewController : UITableViewController <UIAlertViewDelegate, UIActionSheetDelegate>
// chat: a chat row (id, title, color, photo, saved), as for the chat screen.
- (id)initWithChat:(NSDictionary *)chat;
// A message's sender (a person by user id, or a chat posting as itself):
// asks the server for the chat first, then opens its info.
+ (void)openSender:(NSDictionary *)message from:(UIViewController *)from;
@end

// Search in a chat's messages (1.4.0): a search box (results as you type,
// the match in bold, more near the end); a tap opens the chat there with
// the strip that steps through the matches. GET /api/v1/chat/:id/search.
@interface RGChatSearchViewController : UITableViewController <UISearchBarDelegate>
- (id)initWithChat:(NSDictionary *)chat;
// 1.22.0: started with a query (a tapped hashtag); a hashtag or cashtag
// also offers All Chats and Public Posts.
- (id)initWithChat:(NSDictionary *)chat query:(NSString *)query;
@end

// Shared media of a chat (0.9.8): type photos (a grid of photos and
// videos), voice, files or links; more load near the end.
// 1.9.2: the groups and channels shared with a person.
@interface RGCommonChatsViewController : UITableViewController
- (id)initWithChat:(NSDictionary *)chat;
@end

@interface RGSharedViewController : UITableViewController
- (id)initWithChat:(NSDictionary *)chat type:(NSString *)type title:(NSString *)title;
@end
