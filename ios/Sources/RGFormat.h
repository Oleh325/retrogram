#import <UIKit/UIKit.h>

// Shared look: Telegram's accent colors, letter avatars, list times.
@interface RGFormat : NSObject
+ (UIColor *)accentColor:(NSInteger)colorId chatId:(long long)chatId;
+ (void)noteRepliesChat:(long long)chatId;   // (1.17.0)
+ (UIImage *)avatarForTitle:(NSString *)title colorId:(NSInteger)colorId chatId:(long long)chatId saved:(BOOL)saved side:(CGFloat)side;
+ (NSString *)listTime:(NSTimeInterval)unix; // 14:05 today, Mon this week, 12.03.25 older
+ (UIImage *)badgeImageWithColor:(UIColor *)color; // a stretchable pill
+ (NSString *)timeOfDay:(NSTimeInterval)unix;  // 14:05 (or 2:05 PM, as the phone is set)
+ (NSString *)dayLabel:(NSTimeInterval)unix;   // Today, Yesterday, 3 December (2024)
+ (NSInteger)dayNumber:(NSTimeInterval)unix;   // the local day, to compare days
// Stretchable pictures use stretchableImageWithLeftCapWidth:, never
// resizableImageWithCapInsets: (which tiles): iOS 6 over-releases its
// pre-tiled image cache (_UIImageViewPretiledImageCacheKey) when image
// views are resized, which crashed the chat in 0.1.0/0.1.1.
// A chat bubble's stretchable picture: rounded, with a 1 px darker bottom edge.
+ (UIImage *)bubbleImageWithColor:(UIColor *)color edge:(UIColor *)edge;
// Read ticks drawn like the website's (one or two, 11 / 15 x 10 pt).
+ (UIImage *)ticksImage:(BOOL)read color:(UIColor *)color;
// ---- the iOS 6 look (0.2.0), from the website's CSS ----
+ (UIColor *)hex:(unsigned)rgb;
// A bubble with Telegram's corners: 16 pt, 6 pt beside the bubbles of its
// group, square at the tail (on the last of a group).
+ (UIImage *)bubbleImageOut:(BOOL)out first:(BOOL)first last:(BOOL)last;
+ (UIImage *)bubbleImageOut:(BOOL)out first:(BOOL)first last:(BOOL)last round:(BOOL)round;
+ (UIImage *)tailImageOut:(BOOL)out;   // 7 x 12, the website's SVG
+ (UIImage *)navBarImage;               // the glossy blue header
+ (UIImage *)editButtonImage;           // 1.10.7: the same with a checkmark (editing)
+ (UIImage *)sendButtonImage;
+ (UIImage *)roundButtonWith:(NSString *)icon;   // the same button with another icon (1.12.0: mic, camcorder)           // round blue button with the paper plane
// The website's icons (views/icons.js): @"send", @"mute", @"pin", @"bookmark", @"download".
+ (UIImage *)icon:(NSString *)name side:(CGFloat)side color:(UIColor *)color;
// The photo's download button: a 40 pt dark circle with the arrow.
+ (UIImage *)downloadButtonImage;
+ (UIImage *)videoMarkImage;      // play mark on a video tile
// 1.16.1: Select's look, shared by the chat and the media list: drawn
// icons (close, save, delete, reply, forward, eye, arrow), a bottom-bar
// button with its icon (after the word when `right`), the bar's picture.
+ (UIImage *)selectIcon:(NSString *)kind color:(UIColor *)color;
+ (UIButton *)selectBarButton:(NSString *)title icon:(NSString *)icon right:(BOOL)right;
+ (UIImage *)composeBarImage:(CGFloat)height;
@end
