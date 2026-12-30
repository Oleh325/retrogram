#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>

// Formatted message text (app 0.5.5), drawn with CoreText: iOS 6's labels
// can't say which character a tap hit (NSLayoutManager came with iOS 7),
// and links and spoilers need that. Measuring uses CoreText too, so the
// size always matches the drawing.
//
// Entities are the API's { t, o, l, u?, user? } (UTF-16 offsets, as
// NSString): bold, italic, underline, strike, code, pre, spoiler, quote,
// url, email, phone, mention, mentionName, tag. Links are blue; a spoiler
// is a gray block until tapped; a quote gets a bar on its left.

@class RGTextView;

@protocol RGTextViewDelegate <NSObject>
// kind: @"url" (value: the URL), @"email", @"phone", @"mention" (the
// username without @), @"user" (an id) or @"hashtag" (1.22.0: the tag,
// with its # or $) or @"command" (a bot command, /start).
- (void)textView:(RGTextView *)view openLink:(NSString *)kind value:(NSString *)value;
@end

@interface RGTextView : UIView
@property (nonatomic, weak) id<RGTextViewDelegate> delegate;
@property (nonatomic, strong, readonly) NSAttributedString *text;
// Spoilers revealed (by their offset), kept by the row across redraws.
@property (nonatomic, strong) NSMutableSet *revealed;
// Quotes' color (0.6.2): their bar, and their background at a tenth or so
// (Telegram's look); the message's accent, blue in, green out.
@property (nonatomic, strong) UIColor *quoteColor;

// The text with its entities, in the bubble's font and color.
+ (NSAttributedString *)text:(NSString *)text entities:(NSArray *)entities font:(UIFont *)font color:(UIColor *)color;
// 1.4.4: with the API's emoji ([offset, length, picture, old]): new ones
// (and in texts with more than 8 emoji, all) are drawn as pictures, in a
// placeholder character's room. iOS 6's text engine took ~30 ms to measure
// each emoji (a message of 140 took 5 s) and shows new ones as boxes.
+ (NSAttributedString *)text:(NSString *)text entities:(NSArray *)entities emoji:(NSArray *)emoji font:(UIFont *)font color:(UIColor *)color;
// 1.6.2 (the chat list): plain text in a font by name, with spans
// [offset, length, UIColor or font name] (offsets in `text`, applied
// before the emoji are put in) and the API's emoji.
+ (NSAttributedString *)plain:(NSString *)text emoji:(NSArray *)emoji font:(NSString *)fontName size:(CGFloat)size
                        color:(UIColor *)color spans:(NSArray *)spans;
// 1.10.4: the emoji in a text the server didn't mark (names in labels),
// found against the app's emoji pack: [offset, length, picture, old] like
// the API's; empty without a pack.
+ (NSArray *)emojiIn:(NSString *)text;
// Emoji pictures put into CoreText text (the API's ranges, offsets in it).
+ (NSAttributedString *)withEmoji:(NSAttributedString *)plain emoji:(NSArray *)emoji size:(CGFloat)pointSize;
// Its layout within width, made once and kept with the row: size (CGSize,
// whole points), single (one line's width, else -1), lastW (the last
// line's width), decor, and frame (CoreText's, which the view draws).
+ (NSDictionary *)layout:(NSAttributedString *)text width:(CGFloat)width;
// 1.22.4: what a text's end is trimmed of: white space and the invisible
// fillers posts end with (zero-width ones, U+2800, U+3164...).
+ (NSCharacterSet *)blankSet;
- (void)setText:(NSAttributedString *)text layout:(NSDictionary *)layout;
// One CoreText line's emoji pictures, for other views drawing such text
// (1.6.2, RGRichLabel); origin in view coordinates, y = the baseline.
+ (void)drawEmojiIn:(CTLineRef)line origin:(CGPoint)origin view:(UIView *)view;
// 1.20.3: one line's strike lines and (always hidden) spoiler blocks, for
// texts made by plain:...spans: with "rg:strike" / "rg:spoiler" spans.
+ (void)drawDecorIn:(CTLineRef)line origin:(CGPoint)origin;
// Is there a link or a hidden spoiler at this point (so a tap is ours)?
- (BOOL)isActiveAt:(CGPoint)point;
// 1.13.0: lights up a piece of the text (a reply's quote jumped to), then
// fades it out.
- (void)mark:(NSRange)range;
// Where a piece of the text is (view coordinates), or CGRectNull.
- (CGRect)rectOf:(NSRange)range;
// 1.20.2: views drawing emoji with drawEmojiIn tell the custom emoji
// player when they come and go (didMoveToWindow) and when their text
// changes (what played stops).
+ (void)emojiHostMoved:(UIView *)view;
+ (void)emojiTextChanged:(UIView *)view;
@end
