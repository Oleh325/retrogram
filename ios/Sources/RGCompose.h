#import <UIKit/UIKit.h>

// The chat's message box (1.6.0): several lines (it grows with the text up
// to about 5 lines, then scrolls; Return adds a line, the Send button
// sends) and formatting picked on selected text (Format in the text's
// menu: Bold, Italic, Underline, Strikethrough, Spoiler, Monospace, Create
// Link..., Regular), sent as Telegram's formatting.
//
// The formatting is kept here as the API's entities ({ t, o, l, u? },
// UTF-16 offsets, t = bold / italic / underline / strike / spoiler / code /
// link), moved along as the text changes (each change is found by
// comparing the text before and after), and shown by redrawing the text
// with attributes after each change. (iOS 6's UITextView keeps its text as
// web content: attributes of our own wouldn't survive typing.)
@interface RGComposeBox : UIView <UITextViewDelegate, UIAlertViewDelegate>
// Setting it clears the formatting.
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic, readonly) UITextView *textView;
// The text changed (typing, a paste, a pick).
@property (nonatomic, copy) void (^onChange)(void);
// The box wants another height (preferredHeight): lay the bar out again.
@property (nonatomic, copy) void (^onHeight)(void);
@property (nonatomic, readonly) CGFloat preferredHeight;
+ (CGFloat)minHeight;

- (void)setText:(NSString *)text entities:(NSArray *)entities;
// The formatting as it is ({ t, o, l, u? }, sorted).
- (NSArray *)entities;
// The text without the spaces and new lines around it (what's sent), and
// its formatting moved to match (nil when there's none).
- (NSString *)trimmedText;
- (NSArray *)trimmedEntities;
// A piece of the text replaced (an @ suggestion picked): the formatting
// around it stays.
- (void)replaceRange:(NSRange)range withText:(NSString *)text;
// JSON for the send's `entities` field, or nil.
+ (NSString *)json:(NSArray *)entities;
// For showing a message before the server has it: link -> url, as the
// API names them.
+ (NSArray *)shownEntities:(NSArray *)entities;
@end
