#import <UIKit/UIKit.h>

// 1.10.4: a label that draws emoji as the app's emoji pack's pictures
// (Telegram's / Apple's current ones, and those iOS 6 lacks), finding them
// itself ([RGTextView emojiIn:]). Text without any is drawn by UILabel as
// before. One line: alignment, shadow, "..." at the end; attributedText
// with UIKit fonts and colors works too.
@interface RGEmojiLabel : UILabel
// 1.20.0: the server's ranges (custom emoji too) instead of finding them.
@property (nonatomic, strong) NSArray *ranges;
@end
