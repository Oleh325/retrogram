#import <UIKit/UIKit.h>

// The media loader (app 0.5.6), one look everywhere (photos, the viewer,
// and later videos, files, voice and video messages): the website's dark
// circle with a download arrow; while loading, a turning ring with a ✕,
// like Telegram's apps. A tap on the arrow calls onStart, a tap on the ✕
// onCancel (whether the user started it or it started by itself).
//
// A UIButton: on iOS 6 a tap on a button doesn't also fire a tap gesture
// of a view under it (the photo's own tap, the viewer's tap to close).

typedef NS_ENUM(NSInteger, RGLoaderState) {
    RGLoaderHidden,
    RGLoaderDownload,   // the arrow
    RGLoaderLoading,    // the ring and ✕
    RGLoaderBusy        // the ring alone, not tappable (a chat or older messages loading)
};

@interface RGLoader : UIButton
@property (nonatomic, assign) RGLoaderState rgState;
@property (nonatomic, copy) void (^onStart)(void);
@property (nonatomic, copy) void (^onCancel)(void);
// side: the circle's size (40 in chats, like the website; bigger in the viewer).
- (id)initWithSide:(CGFloat)side;
@end
