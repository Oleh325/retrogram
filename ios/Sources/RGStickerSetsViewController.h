#import <UIKit/UIKit.h>

// Your sticker packs (1.7.0, Settings > Sticker Packs): their covers,
// names and sizes in the order the sticker panel shows them. Holding one
// and dragging moves it (reorderInstalledStickerSets); a tap opens the
// pack (Remove is there).
// 1.20.2: initEmoji:YES is Emoji Packs, the custom emoji packs, alike.
@interface RGStickerSetsViewController : UITableViewController
- (id)initEmoji:(BOOL)emoji;
@end
