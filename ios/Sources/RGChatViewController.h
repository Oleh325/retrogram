#import <UIKit/UIKit.h>

// A chat (app 0.1.0): its newest messages, live (polled every 2 s while
// open; the server answers 204 when nothing changed), older ones while
// scrolling up, and a send bar that rides on the keyboard.
@interface RGChatViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
- (id)initWithChatId:(long long)chatId title:(NSString *)title;
@end
