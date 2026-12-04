#import <UIKit/UIKit.h>

// Shared look: Telegram's accent colors, letter avatars, list times.
@interface RGFormat : NSObject
+ (UIColor *)accentColor:(NSInteger)colorId chatId:(long long)chatId;
+ (UIImage *)avatarForTitle:(NSString *)title colorId:(NSInteger)colorId chatId:(long long)chatId saved:(BOOL)saved side:(CGFloat)side;
+ (NSString *)listTime:(NSTimeInterval)unix; // 14:05 today, Mon this week, 12.03.25 older
+ (UIImage *)badgeImageWithColor:(UIColor *)color; // a stretchable pill
@end
