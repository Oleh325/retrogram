#import <UIKit/UIKit.h>

// The chat list's names and previews (1.6.2): text made by RGTextView
// (`plain:emoji:...`) drawn with CoreText, emoji as the pack's pictures
// like in messages. Lines break at words; each "\n" starts a line of its
// own; the last line shown ends in "..." when there's more. Opaque in
// `backgroundColor`; highlighted, the text is white on a clear background.
@interface RGRichLabel : UIView
@property (nonatomic, strong) NSAttributedString *text;
@property (nonatomic, assign) NSInteger lines;        // at most (default 1)
@property (nonatomic, assign) CGFloat lineHeight;     // baseline to baseline
@property (nonatomic, assign) CGFloat ascent;         // the first baseline's distance from the top
@property (nonatomic, assign) CGFloat firstIndent;    // room on the first line (a thumbnail)
@property (nonatomic, assign) BOOL highlighted;
// Fewer lines than room: in the middle of the height, not at the top.
@property (nonatomic, assign) BOOL centered;
// Not centered: a lone line this much lower (1.6.3: the chat list's short
// previews sat tight under the name).
@property (nonatomic, assign) CGFloat singleLineOffset;
// Room for a picture within the text (the chat list's thumbnail after
// "Name: "), `width` wide; where it ended up (label coordinates, a line
// tall), or CGRectNull when there's none.
+ (NSAttributedString *)gap:(CGFloat)width;
- (CGRect)gapRect;
// One line's width, for fitting the name and placing the mute icon after it.
- (CGFloat)naturalWidth;
@end
