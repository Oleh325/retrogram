#import <UIKit/UIKit.h>

// Settings (app 0.6.2, the website's /settings): your profile (a tap edits
// it), Dark theme, Auto-download photos, Log Out and the versions.
@interface RGSettingsViewController : UITableViewController <UIActionSheetDelegate, UIAlertViewDelegate>
// The last /api/v1/settings answer, shown at once next time.
+ (NSDictionary *)lastSettings;
+ (void)setLastSettings:(NSDictionary *)settings;
@end
