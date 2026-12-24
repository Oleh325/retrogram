#import <UIKit/UIKit.h>

// 1.21.0: sending music and files (iOS 6 has no document picker).
//
// RGMusicPicker: iOS's own picker of the iPod library's songs; each one
// without DRM that is on the phone is exported (AVAssetExportSession, M4A,
// its tags and cover kept) for the chat's attachments.
// RGFileBrowser: the app's own Documents folder (put there with iTunes
// File Sharing, or saved from chats: 1.16.1) and, when the system lets
// the app read them (a jailbroken phone), the phone's folders; files are
// ticked, then Send.
// RGFiles: "Open in Retrogram" (a file another app hands over: Mail,
// Safari...) asks which chat it goes to.

@interface RGMusicPicker : NSObject
// done gets the picked MPMediaItems (none when cancelled).
+ (void)pickFrom:(UIViewController *)screen max:(NSUInteger)max done:(void (^)(NSArray *items))done;
// Exports a song into `path` (M4A) in the background; done on the main
// thread with an error message, or nil.
+ (void)export:(id)item to:(NSString *)path done:(void (^)(NSString *error))done;
@end

@interface RGFileBrowser : UITableViewController
// A navigation controller showing the root; done gets the ticked paths.
+ (UINavigationController *)browserWithMax:(NSUInteger)max done:(void (^)(NSArray *paths))done;
@end

@interface RGFiles : NSObject
// The little square of a file in the attachment strip (its extension on a
// page), and a song's (two notes) when it has no cover.
+ (UIImage *)fileTile:(NSString *)ext side:(CGFloat)side;
+ (UIImage *)musicTile:(CGFloat)side;
// A picture file's thumbnail (nil for other files).
+ (UIImage *)thumbOfImageFile:(NSString *)path side:(CGFloat)side;
// From the app delegate's openURL: picks a chat, then opens it with the
// file attached. Kept until the chat list shows when it isn't yet.
+ (BOOL)openFile:(NSURL *)url;
// From the app delegate's openURL: a file (openFile:) or a Telegram link
// (tg:, retrogram:), kept the same way.
+ (BOOL)openURL:(NSURL *)url;
+ (void)chatsShown:(UINavigationController *)nav;
@end

// 1.21.0: Telegram links (t.me, telegram.me, tg://), from messages or
// other apps, opened here: GET /api/v1/link (TDLib reads the link) gives
// a chat (+ a message), an invite (asks, then POST /api/v1/link/join), a
// sticker pack, or a web page (Safari).
@interface RGLinks : NSObject
+ (BOOL)isTelegramLink:(NSString *)url;
+ (void)open:(NSString *)url in:(UINavigationController *)nav;
@end
