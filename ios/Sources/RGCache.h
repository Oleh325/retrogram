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
+ (void)clear;
@end
