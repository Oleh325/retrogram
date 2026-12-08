#import <UIKit/UIKit.h>

// Clear Cache (1.1.18, like Telegram's Storage Usage): a ring of what the
// phone keeps (Images, Stickers, Video Messages, GIFs, Other media), each
// with its size and a checkmark, and Clear Selected. The chats kept for
// opening at once (RGCache) always stay: they're small.
@interface RGStorageViewController : UITableViewController
@end
