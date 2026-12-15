#import <UIKit/UIKit.h>

// One photo in a bubble (a single photo, or a tile of an album grid; app
// 0.3.0 / 0.3.1): Telegram's minithumbnail until loaded, the download button
// (a spinner while loading), then the picture drawn at its size with its
// corners. Each tile loads on its own. A tap on a loaded tile calls onOpen.
// photo: the API's { w, h, mini, src, full, cached, video }.
@interface RGPhotoTile : UIImageView
// 1.13.0: spoilers revealed in this chat are covered again (it was left).
+ (void)coverSpoilers;
@property (nonatomic, copy) void (^onOpen)(RGPhotoTile *tile);
// 0.8.1: a video, GIF or video message (photo.media) that's on the phone:
// play it (a tap on a GIF playing in the bubble opens it bigger).
@property (nonatomic, copy) void (^onPlay)(RGPhotoTile *tile, NSDictionary *media, NSString *file);
@property (nonatomic, strong, readonly) NSDictionary *photo;
// The color around the tile (the bubble's, or the chat's for a bare video
// message), 1.1.18: playing videos get their round corners from a still
// cover in this color, not a mask (iOS 6 redrew masked video offscreen on
// every frame of a scroll: video messages lagged).
@property (nonatomic, strong) UIColor *aroundColor;
// The chat's background, beyond the bubble's rounded corners (1.2.0: the
// tip of the tile's square corner is outside the bubble's wider curve, and
// showed there in the bubble's color). nil: all aroundColor (a bare one).
@property (nonatomic, strong) UIColor *backColor;
- (void)showPhoto:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners;
// A playing video message's ring (1.1.18): is p (in the tile) on it, and
// a drag along it (the chat's recognizer, which the table's scrolling
// waits on: touches given to the tile itself were taken for scrolling).
- (BOOL)ringContains:(CGPoint)p;
- (void)ringDrag:(UIGestureRecognizerState)state at:(CGPoint)p;
// The row's highlight after a jump (1.8.0): a bare circle's corners
// (painted in the chat's color while it plays) take it too, fading like it.
- (void)flash:(UIColor *)color delay:(NSTimeInterval)delay duration:(NSTimeInterval)duration;
// (1.8.0) Takes RGMedia's video layer back (the floating circle let go).
- (void)takeVideo;
@end
