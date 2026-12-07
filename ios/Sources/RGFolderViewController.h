#import <UIKit/UIKit.h>

// Folders (app 0.7.5, the website's /folders): RGFoldersViewController
// lists them (from the menu), RGFolderViewController creates or edits one:
// its name (12 characters at most, Telegram's limit) and its chats, ticked
// from all chats with a search line (ticked ones first), and Delete.
@interface RGFoldersViewController : UITableViewController
@end

@interface RGFolderViewController : UITableViewController <UITextFieldDelegate, UIActionSheetDelegate>
// folderId 0: a new folder, starting with chatId if it isn't 0.
- (id)initWithFolder:(NSInteger)folderId chat:(long long)chatId;
@end
