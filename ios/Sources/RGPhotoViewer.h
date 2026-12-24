#import <UIKit/UIKit.h>

// The full-screen photo viewer (app 0.3.0, 0.3.2, 0.3.3): black, each photo
// fitted to the screen (the picture from the chat first, then the largest
// size). Zoom like the website's: pinch 1-4x around the fingers, pan within
// the edges, double tap to 2.5x and back, single tap closes.
// With a message id it also shows "N of total" and swipes between the
// chat's photos (/api/v1/chat/:id/media?at=, 10 on each side, more fetched
// near the ends); only the photos next to the shown one stay in memory.
@interface RGPhotoViewer : UIViewController <UIScrollViewDelegate>
// msgId 0: just this picture (a video's preview), no counter or swiping.
- (id)initWithChat:(long long)chatId msg:(long long)msgId full:(NSString *)full placeholder:(UIImage *)placeholder;
// A set list of pictures (0.6.2: your profile photos): items { full, ... },
// with "N of total" and swiping, opening at index.
- (id)initWithItems:(NSArray *)items index:(NSInteger)index;
// A chat's pictures (1.6.2: a person's profile photos, a group's or
// channel's photo changes), newest first, from /api/v1/chat/:id/photos,
// presented over vc; `fallback` ({ full, src }, may be nil) alone when the
// list can't be had. Nothing shown when there's no picture at all.
// 1.21.1: a picture sent as a file (media's `image`), alone, with the
// row's thumbnail (`pic`) first.
+ (RGPhotoViewer *)imageFileViewer:(NSDictionary *)media;
+ (void)showPhotosOfChat:(long long)chatId fallback:(NSDictionary *)fallback from:(UIViewController *)vc;
// A hold on the shown photo (0.6.2): its item and the full picture (nil
// while it's still loading).
@property (nonatomic, copy) void (^onHold)(RGPhotoViewer *viewer, NSDictionary *item, UIImage *image);
- (void)close;
@end
