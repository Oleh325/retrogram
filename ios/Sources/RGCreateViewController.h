#import <UIKit/UIKit.h>

// New Group / New Channel (app 0.6.2, the website's /new/group and
// /new/channel). A group: a name and members ticked from your contacts
// (a search line filters them, ticked ones first). A channel: a name and
// a description. Create opens the new chat.
@interface RGCreateViewController : UITableViewController <UITextFieldDelegate, UITextViewDelegate>
- (id)initChannel:(BOOL)channel;
// 1.10.7: Add Members to a group: the same contact list (people already
// in it left out), Add sends them; onAdded runs after.
- (id)initAddingTo:(long long)chatId except:(NSSet *)memberIds;
@property (nonatomic, copy) void (^onAdded)(void);
@end
