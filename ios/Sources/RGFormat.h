#import <UIKit/UIKit.h>

// Shared look: Telegram's accent colors, letter avatars, list times.
@interface RGFormat : NSObject
+ (UIColor *)accentColor:(NSInteger)colorId chatId:(long long)chatId;
+ (UIImage *)avatarForTitle:(NSString *)title colorId:(NSInteger)colorId chatId:(long long)chatId saved:(BOOL)saved side:(CGFloat)side;
+ (NSString *)listTime:(NSTimeInterval)unix; // 14:05 today, Mon this week, 12.03.25 older
+ (UIImage *)badgeImageWithColor:(UIColor *)color; // a stretchable pill
+ (NSString *)timeOfDay:(NSTimeInterval)unix;  // 14:05 (or 2:05 PM, as the phone is set)
+ (NSString *)dayLabel:(NSTimeInterval)unix;   // Today, Yesterday, 3 December (2024)
+ (NSInteger)dayNumber:(NSTimeInterval)unix;   // the local day, to compare days
// A chat bubble's stretchable picture: rounded, with a 1 px darker bottom edge.
+ (UIImage *)bubbleImageWithColor:(UIColor *)color edge:(UIColor *)edge;
@end
