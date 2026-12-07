#import <UIKit/UIKit.h>

// Edit profile (app 0.6.2, the website's /settings/profile): the photo (a
// tap shows all of them, "1 of N"; holding one offers Save Image / Delete),
// Choose a New Photo (iOS's own Move and Scale crops it), name, bio and
// @username, saved with Save.
@interface RGProfileViewController : UITableViewController <UITextFieldDelegate, UITextViewDelegate,
    UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end
