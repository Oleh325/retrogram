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

// Is the file itself already on the phone (memory or disk)?
+ (BOOL)haveFile:(NSString *)url;

// The plain picture, decoded (for the viewer).
+ (void)full:(NSString *)url done:(RGImageDone)done;

// Telegram's minithumbnail (base64 JPEG, ~40 px) drawn at size, rounded.
+ (UIImage *)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners;

@end
