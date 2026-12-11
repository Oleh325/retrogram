#import <UIKit/UIKit.h>

// Snow falling in a navigation bar (1.6.3, winter holidays): a
// CAEmitterLayer (drawn by the GPU, cheap on the 4S) in a view under the
// bar's title and buttons, clipped to the bar. Touches pass through.
@interface RGSnow : UIView
+ (void)showIn:(UINavigationBar *)bar;
+ (void)removeFrom:(UINavigationBar *)bar;
@end
