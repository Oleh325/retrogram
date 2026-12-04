#import <UIKit/UIKit.h>

// A row of the chat: a message bubble, a date line or a service message.
// Rows are NSMutableDictionaries made by the chat screen:
//   kind: @"msg" / @"day" / @"service"; msg: the API message;
//   first / last: first or last bubble of a group (name on the first, a
//   bigger gap after the last); name: show the sender's name.
// +prepare:width: measures a row once and keeps the frames in it.
@interface RGMessageCell : UITableViewCell
+ (CGFloat)prepare:(NSMutableDictionary *)row width:(CGFloat)width;
- (void)showRow:(NSDictionary *)row;
@end
