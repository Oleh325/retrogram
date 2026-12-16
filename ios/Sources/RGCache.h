#import <Foundation/Foundation.h>

// What the app last saw, kept on disk (0.5.5): the chat list and each
// opened chat's newest messages, as the API's JSON, in Library/Caches/data.
// The app opens on it at once (also offline) and then refreshes it.
// Writes happen in the background; at most kMaxChats chats are kept (the
// least recently saved go). Cleared at log out.
@interface RGCache : NSObject
+ (NSDictionary *)chatList;
+ (void)saveChatList:(NSDictionary *)json;
+ (NSDictionary *)chat:(long long)chatId;
+ (void)saveChat:(long long)chatId answer:(NSDictionary *)json;
// The newest message id kept for a chat (0 if none).
+ (long long)newestId:(long long)chatId;
// A forum's topics (1.4.3): each topic's answer (thread "topic=5"; other
// threads aren't kept) and the topic list (the API's /topics answer).
+ (NSDictionary *)chat:(long long)chatId thread:(NSString *)thread;
+ (void)saveChat:(long long)chatId thread:(NSString *)thread answer:(NSDictionary *)json;
+ (long long)newestId:(long long)chatId thread:(NSString *)thread;
+ (NSDictionary *)topics:(long long)chatId;
+ (void)saveTopics:(long long)chatId answer:(NSDictionary *)json;
// 1.10.4: the reactions a chat allows (the menu's row), kept per chat:
// shown at once, then updated from the server's answer.
+ (NSArray *)reactions:(long long)chatId;
+ (void)saveReactions:(long long)chatId list:(NSArray *)list;
// 1.14.0: a folder's or the archive's rows ("folder=5", "list=archive"),
// kept for good (Library, not Caches: iOS may empty those), so the tab
// shows its chats at once. Cleared with the rest at log out.
+ (NSDictionary *)list:(NSString *)list;
+ (void)saveList:(NSString *)list answer:(NSDictionary *)json;
+ (void)clear;
+ (void)accountChanged;   // (1.10.0) another account's files from now on
@end
