#import "RGChatViewController+Private.h"

// swipe to reply (0.4.1).
@implementation RGChatViewController (Swipe)

#pragma mark - swipe to reply (0.4.1)

- (UIImage *)replyArrowImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    [[UIColor colorWithWhite:0 alpha:0.25] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, 30, 30));
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(13, 9)];
    [p addLineToPoint:CGPointMake(8, 14)];
    [p addLineToPoint:CGPointMake(13, 19)];
    [p moveToPoint:CGPointMake(8, 14)];
    [p addCurveToPoint:CGPointMake(22, 21) controlPoint1:CGPointMake(17, 14) controlPoint2:CGPointMake(22, 15)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [[UIColor whiteColor] setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)ringDragged:(UIPanGestureRecognizer *)g {
    RGPhotoTile *tile = self.rgRingTile;
    if (!tile) return;
    [tile ringDrag:g.state at:[g locationInView:tile]];
}

- (void)swiped:(UIPanGestureRecognizer *)pan {
    RGMessageCell *cell = self.rgSwipeCell;
    if (!cell) return;
    CGFloat dx = MAX(-kSwipeMax, MIN(0, [pan translationInView:self.rgTable].x));
    CGRect cf = cell.frame;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        // (The bounds' origin, not a transform: the cell sets its content
        // view's frame on every layout, and a transform didn't show.)
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = -dx;
        cell.contentView.bounds = bounds;
        UIImageView *arrow = self.rgSwipeArrow;
        arrow.hidden = NO;
        [self.rgTable bringSubviewToFront:arrow];
        CGFloat k = MIN(1, -dx / kSwipeReply);
        arrow.alpha = k;
        arrow.center = CGPointMake(CGRectGetMaxX(cf) - 22 + (1 - k) * 20, CGRectGetMidY(cf));
        return;
    }
    BOOL reply = pan.state == UIGestureRecognizerStateEnded && -dx >= kSwipeReply;
    NSDictionary *m = self.rgSwipeMsg;
    self.rgSwipeCell = nil;
    self.rgSwipeMsg = nil;
    [UIView animateWithDuration:0.2 animations:^{
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = 0;
        cell.contentView.bounds = bounds;
        self.rgSwipeArrow.alpha = 0;
    } completion:^(BOOL done) {
        self.rgSwipeArrow.hidden = YES;
    }];
    if (reply) [self startReply:m];
}

#pragma mark - links, join, mute (0.5.5)

@end
