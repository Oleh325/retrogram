#import <UIKit/UIKit.h>

// 1.11.0: Reply with Quote: the message's text, to select the piece to
// quote. Quote gives the piece and where it starts (UTF-16, as the
// server wants it); nothing selected: the whole text.
@interface RGQuotePicker : UIViewController
- (id)initWithText:(NSString *)text picked:(void (^)(NSString *quote, NSUInteger position))picked;
@end
