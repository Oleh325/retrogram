#import <UIKit/UIKit.h>

// Pictures from the server (app 0.3.0): /file/<id>?u=<unique id> links from
// the API, fetched on the same session cookie, at most 3 at a time.
//
// Results are drawn off the main thread at the size they're shown, already
// clipped (a circle for avatars, rounded corners for photos), so scrolling
// never decodes or masks anything (masksToBounds would be offscreen
// rendering on every frame on the 4S).
//
// Kept in memory (NSCache) and, for links with ?u= (the server marks those
// as never changing), on disk in Library/Caches/images/.

typedef void (^RGImageDone)(UIImage *image);   // nil when it failed

extern NSString * const RGEmojiPackChanged;

@interface RGImages : NSObject

// A finished picture from memory, or nil.
+ (UIImage *)cached:(NSString *)url key:(NSString *)key;

// side: a circle of that many points.
+ (UIImage *)cachedCircle:(NSString *)url side:(CGFloat)side;
+ (void)circle:(NSString *)url side:(CGFloat)side done:(RGImageDone)done;

// A photo drawn at size with these corner radii (top-left, top-right,
// bottom-right, bottom-left; UIEdgeInsets as four numbers).
+ (UIImage *)cachedPhoto:(NSString *)url size:(CGSize)size corners:(UIEdgeInsets)corners;
+ (void)photo:(NSString *)url size:(CGSize)size corners:(UIEdgeInsets)corners done:(RGImageDone)done;

// Clear cache (1.1.18): everything kept, in memory and on disk.
+ (void)clearAll;
+ (void)accountChanged;   // (1.10.0)
// The Clear Cache page: bytes on disk { images, stickers } (any thread),
// and deleting either (memory is cleared too).
+ (NSDictionary *)usage;
+ (NSString *)folder;      // (1.14.0: for the cache limits)
+ (BOOL)isEmojiFile:(NSString *)name;
+ (void)clearImages:(BOOL)images stickers:(BOOL)stickers;

// Is it being fetched from the server now (or waiting to be)?
+ (BOOL)isLoading:(NSString *)url;
// Stops fetching it (0.5.6, the loader's ✕); whoever waits gets nil.
+ (void)cancel:(NSString *)url;

// Is the file itself already on the phone (memory or disk)?
+ (BOOL)haveFile:(NSString *)url;

// The plain picture, decoded (for the viewer).
+ (void)full:(NSString *)url done:(RGImageDone)done;
// 1.21.2: the file's bytes as they came (kept, else fetched), on the main
// thread: saving a photo as it is.
+ (void)bytes:(NSString *)url done:(void (^)(NSData *data))done;

// A picture that's already on the phone (1.1.18: a photo or video preview
// just sent from here): url is served from this file, and kept on disk under
// it when the link names the file (?u=).
+ (void)useLocal:(NSString *)file forURL:(NSString *)url;

// Moves these (if waiting) to the front of the queue, urls[0] first
// (1.1.17: the queue takes the newest first, so a grid loaded from the
// bottom up and the panel's pack covers came last).
+ (void)prioritize:(NSArray *)urls;
// The screen on screen (1.4.4: a chat's key, or "list"): its pictures go
// first, and other screens' downloads that are running go back in the
// queue (not dropped: they finish once this screen's are done).
+ (void)setFocus:(NSString *)focus;
// Downloads this server's emoji pack when it has a new one (1.4.4): its
// /emoji/ pictures are then never asked for.
+ (void)updateEmojiPack;
// Is a pack on the phone (any version)? And how its download goes:
// { state: checking | making | downloading | unpacking | done | offline |
// failed, got, total (bytes) }, nil before the first ask; changes post
// RGEmojiPackChanged (main thread).
+ (BOOL)hasEmojiPack;
// Is this /emoji/ picture in the pack? (Any thread.)
+ (BOOL)packHas:(NSString *)url;
+ (NSDictionary *)emojiPackState;

// Stickers (1.1.17): the picture fitted in size, transparency kept.
+ (UIImage *)cachedSticker:(NSString *)url size:(CGSize)size;
+ (void)sticker:(NSString *)url size:(CGSize)size done:(RGImageDone)done;
// A video sticker's looping GIF as an animated UIImage at size (frames
// drawn at 1x: iOS 6 keeps them all in memory; the last 3 are kept).
+ (void)animation:(NSString *)url size:(CGSize)size done:(RGImageDone)done;
// 1.20.2: a custom emoji's in text: small, at the screen's scale (12 kept).
+ (void)emojiAnimation:(NSString *)url size:(CGSize)size done:(RGImageDone)done;

// Telegram's minithumbnail (base64 JPEG, ~40 px) drawn at size, rounded.
+ (UIImage *)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners;
// 1.22.2: a minithumbnail already made, or made in the background.
+ (UIImage *)cachedMini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners;
+ (void)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners done:(void (^)(UIImage *image))done;
// (1.13.0) What covers a spoiler photo / video until a tap: a dark wash
// with specks, rounded like the tile (kept per size and corners).
+ (UIImage *)spoilerCover:(CGSize)size corners:(UIEdgeInsets)corners;
// Its own size in pixels (for its shape), or zero.
+ (CGSize)miniSize:(NSString *)base64;

@end
