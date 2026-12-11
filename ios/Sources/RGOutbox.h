#import <UIKit/UIKit.h>

// Sending (1.3.0): every message (text, a reply, photos and videos, a
// sticker or GIF) goes into this queue, kept on the phone
// (Library/Outbox), and is sent from here one at a time, in order within
// each chat. Without a connection it waits (a clock on the bubble) and
// goes once the server can be reached again, also after the app was
// closed. When the server refuses one it stays as "Not sent" (Retry /
// Delete). Photos and videos upload here too, so leaving the chat doesn't
// stop them, and while there's work the app asks iOS for time in the
// background. Each send carries the item's id (client_id): the server
// doesn't send a repeat twice when an answer got lost.
//
// An item: { chat, thread ("" or the chat's thread query), path ("/send"
// or "/sticker"), fields, attachments (the chat's picked ones), show (how
// a sticker / GIF looks while queued) }.

extern NSString * const RGOutboxChanged;      // userInfo: chat
extern NSString * const RGOutboxSent;         // userInfo: chat, thread, answer, item
extern NSString * const RGOutboxFailed;       // userInfo: chat, thread, message
extern NSString * const RGAttachmentChanged;  // object: the attachment; userInfo: error (refused)

@interface RGOutbox : NSObject
+ (RGOutbox *)shared;
// Where picked photos and videos are kept until they're sent.
+ (NSString *)folder;
- (void)add:(NSMutableDictionary *)item;
// The queued ones of a chat (or thread) as messages to show: a clock, or
// state "failed". Each carries uid (its item).
- (NSArray *)pendingIn:(long long)chat thread:(NSString *)thread;
- (BOOL)isSendingIn:(long long)chat;
- (NSDictionary *)itemWithId:(NSString *)uid;
- (void)retry:(NSString *)uid;
- (void)cancel:(NSString *)uid;
- (void)accountChanged;   // (1.10.0)
- (void)clear;     // logging out, another server
// A picked photo or video (kind, file, preview, w, h): uploaded now, so it's
// usually ready when sent. state: preparing / uploading / waiting (no
// connection) / processing (a video on the server, progress) / ready /
// error (refused: hard, error).
- (void)upload:(NSMutableDictionary *)attachment chat:(long long)chat;
- (void)drop:(NSMutableDictionary *)attachment;   // removed before sending
- (void)kick;      // try again now
// The newest waiting message of each chat, for the chat list (1.3.1): chat
// id -> { text, date, failed }.
- (NSDictionary *)latestByChat;
// Photos and videos it sent (1.3.1): once a chat's answer has them, their
// files go into the image / media cache (no download button), also after
// the app was closed. Until then they wait here, counted and cleared by
// Clear Cache like the rest (photos with images, videos with other media).
- (void)useSentFiles:(NSArray *)messages chat:(long long)chat;
- (NSDictionary *)sentFilePaths;              // { photo: [paths], video: [paths] }
- (void)clearSentFiles:(NSString *)kind;      // photo / video
// Read up to a message (1.4.4): told to the server (POST /seen with that
// id: everything up to it is read), also later when it was read offline;
// kept with the queue. The chat list shows it as read at once (RGChatRead).
- (void)read:(long long)chat thread:(NSString *)thread upTo:(long long)messageId;
// The newest message read in a chat (whole chats), what the server may
// not show yet: chat id -> id.
- (NSDictionary *)readUpTo;
// Read counts on the phone first (1.6.2). The chat posts RGChatRead; the
// list notes it with the count the server showed then (`base`), and shows
// each row through shownRow:thread:, which keeps our count (what's left
// on screen, plus what came since) until the server has caught up: its
// read line reaches ours, or its count goes below `base`.
- (void)noteRead:(NSDictionary *)info base:(NSInteger)serverUnread;
- (NSDictionary *)shownRow:(NSDictionary *)row thread:(NSString *)thread;
@end

// Posted by the chat: userInfo chat, thread, upTo, left (its unread
// messages after upTo), newest (its newest message).
extern NSString * const RGChatRead;
