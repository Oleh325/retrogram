#import <UIKit/UIKit.h>

// 1.11.0: a picked photo before it's sent (a tap on it in the row over
// the box): seen big, cropped (drag the frame's corners or edges, or move
// it) and drawn on (a few colors, Undo). Done gives the new picture (nil:
// nothing changed), Cancel leaves it as it was.
@interface RGPhotoEditor : UIViewController
- (id)initWithImage:(UIImage *)image done:(void (^)(UIImage *edited))done;
@end
