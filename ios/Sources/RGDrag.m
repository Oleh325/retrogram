#import "RGDrag.h"
#import <QuartzCore/QuartzCore.h>

@interface RGRowDrag ()
@property (nonatomic, weak) UITableView *table;
@property (nonatomic, strong) UIImageView *lifted;
@property (nonatomic, strong) NSIndexPath *at;
@property (nonatomic, assign) CGFloat grab;          // finger to the row's top
@property (nonatomic, assign) CGPoint lastInWindow;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, readwrite) BOOL active, changed;
@end

@implementation RGRowDrag

- (id)initWithTable:(UITableView *)table {
    if ((self = [super init])) _table = table;
    return self;
}

- (void)dealloc {
    [_timer invalidate];
}

- (BOOL)begin:(CGPoint)point {
    UITableView *t = self.table;
    NSIndexPath *p = [t indexPathForRowAtPoint:point];
    if (!p || (self.canMove && !self.canMove(p))) return NO;
    UITableViewCell *cell = [t cellForRowAtIndexPath:p];
    if (!cell) return NO;
    UIGraphicsBeginImageContextWithOptions(cell.bounds.size, YES, 0);
    [cell.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *picture = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIImageView *lifted = [[UIImageView alloc] initWithImage:picture];
    lifted.frame = cell.frame;
    // (One picture at a time: a shadow is fine here.)
    lifted.layer.shadowColor = [UIColor blackColor].CGColor;
    lifted.layer.shadowOpacity = 0.35f;
    lifted.layer.shadowRadius = 6;
    lifted.layer.shadowOffset = CGSizeMake(0, 2);
    lifted.layer.shadowPath = [UIBezierPath bezierPathWithRect:lifted.bounds].CGPath;
    [t addSubview:lifted];
    self.lifted = lifted;
    self.at = p;
    self.grab = point.y - cell.frame.origin.y;
    self.lastInWindow = [t convertPoint:point toView:nil];
    self.active = YES;
    self.changed = NO;
    cell.hidden = YES;
    [UIView animateWithDuration:0.15 animations:^{ lifted.alpha = 0.92f; }];
    self.timer = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(edgeScroll) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    return YES;
}

- (void)move:(CGPoint)point {
    if (!self.active) return;
    UITableView *t = self.table;
    self.lastInWindow = [t convertPoint:point toView:nil];
    CGRect f = self.lifted.frame;
    f.origin.y = MAX(0, MIN(t.contentSize.height - f.size.height, point.y - self.grab));
    self.lifted.frame = f;
    [t bringSubviewToFront:self.lifted];
    // The row under the picture's middle makes room, one step at a time.
    NSIndexPath *over = [t indexPathForRowAtPoint:CGPointMake(10, CGRectGetMidY(f))];
    while (over && over.section == self.at.section && over.row != self.at.row) {
        NSInteger step = over.row > self.at.row ? 1 : -1;
        NSIndexPath *next = [NSIndexPath indexPathForRow:self.at.row + step inSection:self.at.section];
        if (self.canMove && !self.canMove(next)) break;
        if (self.moved) self.moved(self.at.row, next.row);
        [t moveRowAtIndexPath:self.at toIndexPath:next];
        self.at = next;
        self.changed = YES;
    }
    [t cellForRowAtIndexPath:self.at].hidden = YES;
}

// Near the top or bottom of what shows: the table scrolls, the row along.
- (void)edgeScroll {
    UITableView *t = self.table;
    if (!self.active || !t.window) return;
    CGPoint p = [t convertPoint:self.lastInWindow fromView:nil];
    CGFloat top = t.contentOffset.y + t.contentInset.top, bottom = t.contentOffset.y + t.bounds.size.height - t.contentInset.bottom;
    CGFloat dy = 0;
    if (p.y < top + 50) dy = -MIN(10, (top + 50 - p.y) / 4);
    else if (p.y > bottom - 50) dy = MIN(10, (p.y - bottom + 50) / 4);
    if (!dy) return;
    CGFloat minY = -t.contentInset.top, maxY = MAX(minY, t.contentSize.height - t.bounds.size.height + t.contentInset.bottom);
    CGFloat y = MAX(minY, MIN(maxY, t.contentOffset.y + dy));
    if (y == t.contentOffset.y) return;
    t.contentOffset = CGPointMake(0, y);
    [self move:[t convertPoint:self.lastInWindow fromView:nil]];
}

- (void)end {
    if (!self.active) return;
    self.active = NO;
    [self.timer invalidate];
    self.timer = nil;
    UITableView *t = self.table;
    UIImageView *lifted = self.lifted;
    self.lifted = nil;
    CGRect home = [t rectForRowAtIndexPath:self.at];
    [UIView animateWithDuration:0.2 animations:^{
        lifted.frame = home;
        lifted.alpha = 1;
    } completion:^(BOOL done) {
        for (UITableViewCell *c in t.visibleCells) c.hidden = NO;
        [lifted removeFromSuperview];
    }];
}

@end
