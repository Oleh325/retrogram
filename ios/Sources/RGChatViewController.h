#import <UIKit/UIKit.h>
#import "RGMessageCell.h"

// A chat (app 0.1.0): its newest messages, live (polled every 2 s while
// open; the server answers 204 when nothing changed), older ones while
// scrolling up, and a send bar that rides on the keyboard.
@interface RGChatViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, RGMessageCellDelegate, UIActionSheetDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, readonly) long long rgChatId;
// 1.10.2, Peek (a chat's picture held in the list): shown in a card
// (RGPeekController in RGChatListViewController.m) without the send bar,
// marking nothing read.
@property (nonatomic, assign) BOOL rgPeek;
// A chat row of /api/v1/chats (id, title, color, saved).
- (id)initWithChat:(NSDictionary *)chat;
// A topic or a post's comments (0.7.5): thread = the API's query for it
// ("topic=5", "thread=..&from=..&post=..").
- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread;
// A topic opened from its row (1.6.2): where its unread line goes.
- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread lastRead:(long long)lastRead;
// The screen a chat row opens: a forum's topics, else the chat.
+ (UIViewController *)screenFor:(NSDictionary *)chat;
// Opens with a "Forward message" strip (0.4.1): sending forwards these.
// Forgets the chats kept in memory (at log out).
+ (void)clearCache;
+ (void)accountChanged;   // (1.10.0)
// Forgets only the rows kept in memory (a theme change: they hold its colors).
+ (void)clearMemory;
// Opens at this message once loaded (0.5.5: search results, t.me posts).
- (void)openAt:(long long)messageId;
// 1.13.0: and lights up the quoted words there (a reply's quote).
- (void)openAt:(long long)messageId quote:(NSString *)quote position:(NSInteger)position;
// A search result (1.4.0): opens at it with a strip in the pinned banner's
// place: the query, "N of M", ▲ (older match) / ▼ (newer), ✕. found: the
// search's answer so far ({ ids (newest first), total, next }).
- (void)openAt:(long long)messageId search:(NSString *)query found:(NSDictionary *)found;
// Album items in a row become one message (albumItems, ids), as in a chat.
+ (NSArray *)mergeAlbums:(NSArray *)messages;
- (void)startForwardFrom:(long long)chatId ids:(NSString *)ids line:(NSString *)line;
@end
