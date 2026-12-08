#import <UIKit/UIKit.h>
#import <AssetsLibrary/AssetsLibrary.h>

// Picking several photos and videos at once (app 0.9.8): iOS 6's own picker
// takes one at a time. Opens on the Camera Roll (newest at the bottom, like
// Photos; Back lists the albums); taps tick up to `max`, Done hands them over.
// The assets live as long as `library` (one for the whole app).
@interface RGAssetPicker : NSObject
+ (ALAssetsLibrary *)library;
+ (UINavigationController *)pickerWithMax:(NSUInteger)max done:(void (^)(NSArray *assets))done;
@end
