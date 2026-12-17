#import <UIKit/UIKit.h>

// 1.18.0: managing a group or channel where we're the owner or an admin
// (from the info's "..." menu): picture, name, description, public link
// or invite link, permissions and slow mode, admins and their rights,
// members (remove), removed users, join requests, history for new
// members, topics, signatures, saving content, reactions, auto-delete, and
// deleting it. GET /api/v1/chat/:id/manage and its POSTs; each screen
// shows only what our rights allow.
@interface RGManageViewController : UITableViewController
// chat: a chat row (id, title, color, photo). onChanged: after any change
// (the info screen loads again).
- (id)initWithChat:(NSDictionary *)chat onChanged:(void (^)(void))onChanged;
@end
