#import <UIKit/UIKit.h>

// The full-screen photo viewer (app 0.3.0): black, the photo fitted to the
// screen, the shown size first and then the largest (`full`) when it
// arrives. Pinch or double tap zooms (UIScrollView); a single tap closes.
@interface RGPhotoViewer : UIViewController <UIScrollViewDelegate>
- (id)initWithURL:(NSString *)full placeholder:(UIImage *)placeholder;
@end
