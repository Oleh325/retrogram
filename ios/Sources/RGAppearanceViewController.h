#import <UIKit/UIKit.h>

// Settings > Appearance (1.19.0), like Telegram's: a small chat at the top
// showing the look, the settings under it (theme, background, bubble
// colors, text size, corners, gloss, chats' own themes, big emoji, snow).
@interface RGAppearanceViewController : UITableViewController
@end

// A few made-up messages over a background, drawn like a chat's.
@interface RGLookPreview : UIView
@property (nonatomic, strong) NSDictionary *background;   // nil: the current one
- (void)reload;
@end
