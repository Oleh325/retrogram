#import <UIKit/UIKit.h>

// A GIF opened bigger (app 0.8.1, like the website's viewer with just the
// picture): black, the GIF (a silent MP4) looping, fitted to the screen.
// A tap closes it.
@interface RGGifViewer : UIViewController
- (id)initWithFile:(NSString *)file;
@end
