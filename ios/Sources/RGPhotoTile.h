#import <UIKit/UIKit.h>

// One photo in a bubble (a single photo, or a tile of an album grid; app
// 0.3.0 / 0.3.1): Telegram's minithumbnail until loaded, the download button
// (a spinner while loading), then the picture drawn at its size with its
// corners. Each tile loads on its own. A tap on a loaded tile calls onOpen.
// photo: the API's { w, h, mini, src, full, cached, video }.
@interface RGPhotoTile : UIImageView
@property (nonatomic, copy) void (^onOpen)(RGPhotoTile *tile);
// 0.8.1: a video, GIF or video message (photo.media) that's on the phone:
// play it (a tap on a GIF playing in the bubble opens it bigger).
@property (nonatomic, copy) void (^onPlay)(RGPhotoTile *tile, NSDictionary *media, NSString *file);
@property (nonatomic, strong, readonly) NSDictionary *photo;
- (void)showPhoto:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners;
@end
