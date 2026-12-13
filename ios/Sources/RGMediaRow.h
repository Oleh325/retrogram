#import <UIKit/UIKit.h>

// A voice message, a song or a file in a bubble (app 0.8.1, the website's
// .voice / .audio / .doc rows): a 40 pt button (play / pause, a download
// arrow, a turning ring with a ✕ while loading; files: a rounded square
// with the extension), the title and a line under it (duration, size,
// progress, the time played). A tap plays or pauses audio here, and loads
// a file, then hands it to onOpen.
//
// A UIButton: on iOS 6 its tap doesn't also select the table row (which
// opens the message menu).
@interface RGMediaRow : UIButton
@property (nonatomic, copy) void (^onOpen)(NSDictionary *media, NSString *file);
// room: points kept free at the right of the second line (the time).
- (void)showMedia:(NSDictionary *)media out:(BOOL)out room:(CGFloat)room;
// 1.10.5: the "→A" button (transcribe; "∧" while the text shows), on
// voice rows when the media has `transcribe`; onTranscribe gets the media.
@property (nonatomic, copy) void (^onTranscribe)(NSDictionary *media);
+ (UIButton *)transcribeButton:(BOOL)shown tint:(UIColor *)tint back:(UIColor *)back;
+ (NSString *)sizeText:(long long)bytes;
+ (NSString *)durationText:(NSTimeInterval)seconds;
@end
