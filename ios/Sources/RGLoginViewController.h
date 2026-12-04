#import <UIKit/UIKit.h>

// Logging in, step by step as the server's state says: phone number (and
// the server's address), code, 2FA password. One grouped table whose
// field changes with the step.
@interface RGLoginViewController : UITableViewController <UITextFieldDelegate>
- (id)initWithState:(NSDictionary *)state;
@end
