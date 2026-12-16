#import <UIKit/UIKit.h>

// Clear Cache (1.1.18, like Telegram's Storage Usage): a ring of what the
// phone keeps (Images, Stickers, Video Messages, GIFs, Other media), each
// with its size and a checkmark, and Clear Selected. The chats kept for
// opening at once (RGCache) always stay: they're small.
@interface RGStorageViewController : UITableViewController
// 1.14.0: Keep Media (days, 0 = forever) and Maximum Size (MB, 0 = no
// limit), off by default; applied in the background at launch, on
// becoming active and when changed: older pictures and media go first.
+ (void)applyLimits;
@end
