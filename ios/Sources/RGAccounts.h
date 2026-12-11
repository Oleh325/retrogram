#import <Foundation/Foundation.h>

// Several Telegram accounts in one app (1.10.0). Each account is its own
// server session (its rg_sid cookie) with its own kept chats, media,
// sticker lists and outbox; pictures kept by their unique id (`?u=`) are
// shared. Only one is live at a time: switching puts the other's cookies
// in iOS's cookie storage, and the screens are made again.
//
// The account from before 1.10 is "main", and its files stay where they
// were (Caches/data, Caches/media, Library/Outbox...); others live under
// Caches/Accounts/<key>/ and Library/Accounts/<key>/.

extern NSString * const RGAccountChanged;   // posted after a switch (cookies already swapped)
extern const NSUInteger RGMaxAccounts;

@interface RGAccounts : NSObject

+ (NSString *)current;
// The other accounts that finished logging in: [{ key, me }], the most
// recently used first.
+ (NSArray *)others;
+ (NSDictionary *)currentMe;
+ (BOOL)canAdd;
// Another account to go back to (the login screen's Cancel).
+ (BOOL)canGoBack;

// The current account's folder `name` (made when missing), in Caches or
// Library. Safe from any thread.
+ (NSString *)folder:(NSString *)name caches:(BOOL)caches;

// The current account's profile, from a /api/v1/state answer.
+ (void)noteState:(NSDictionary *)state;
// The key of another account logged in as this Telegram user, or nil.
+ (NSString *)otherWithUser:(long long)userId;

// 1.10.1: another account's unread chats (notifications on), as last
// heard (-1: not yet). refreshUnread asks each other account's session
// (at most once a minute each); `changed` runs on the main thread when
// a count changed.
+ (NSInteger)unreadOf:(NSString *)key;
+ (void)refreshUnread:(void (^)(void))changed;

// A new account: a fresh session (no cookie), its own empty folders.
+ (void)startAdding;
// Makes `key` the live account. Posts RGAccountChanged.
+ (void)switchTo:(NSString *)key;
// The current account is gone (logged out, or given up while logging
// in): switches to the most recent other one and deletes this one's
// entry and files. NO when there's no other (nothing changes then).
+ (BOOL)dropCurrent;
// Another server (Settings > Advanced): every other account is logged
// out of the old one, quietly, and forgotten.
+ (void)logOutOthers;

@end
