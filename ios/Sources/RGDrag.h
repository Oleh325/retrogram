#import <UIKit/UIKit.h>

// Reordering a table's rows by holding and dragging (1.7.0): the owner's
// long press drives it (begin / move / end), so a hold that doesn't move
// can still do something else (the chat list's sheet). The row lifts (a
// picture of it follows the finger), the rows it passes make room, and
// near the table's edges it scrolls. The model is the owner's: `moved`
// is called for every step (update the array, then the table is told).
@interface RGRowDrag : NSObject
- (id)initWithTable:(UITableView *)table;
@property (nonatomic, copy) BOOL (^canMove)(NSIndexPath *path);   // the row may move / be passed
@property (nonatomic, copy) void (^moved)(NSInteger from, NSInteger to);
@property (nonatomic, readonly) BOOL active;
@property (nonatomic, readonly) BOOL changed;   // any step made
// point: the press's location in the table. NO when that row can't move.
- (BOOL)begin:(CGPoint)point;
- (void)move:(CGPoint)point;
// Puts the row down where it is (back in its place when nothing moved).
- (void)end;
@end
