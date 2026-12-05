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
@end
