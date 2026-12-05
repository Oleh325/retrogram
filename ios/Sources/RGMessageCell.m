#import "RGMessageCell.h"
#import "RGFormat.h"

static const CGFloat kMaxBubble = 236;  // widest bubble (of 320)
static const CGFloat kPadX = 10;        // text inside the bubble
static const CGFloat kPadY = 6;
static const CGFloat kSide = 12;        // bubble to screen edge (room for the 7 pt tail)
static const CGFloat kAvatar = 32;      // a sender's circle in groups (the website's .avatar.small)

static UIFont *textFont(void) { static UIFont *f; if (!f) f = [UIFont systemFontOfSize:16]; return f; }
static UIFont *nameFont(void) { static UIFont *f; if (!f) f = [UIFont boldSystemFontOfSize:13]; return f; }
static UIFont *timeFont(void) { static UIFont *f; if (!f) f = [UIFont systemFontOfSize:11]; return f; }
static UIFont *dayFont(void) { static UIFont *f; if (!f) f = [UIFont boldSystemFontOfSize:13]; return f; }

static UIColor *rgb(unsigned c) {
    return [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
}

UIColor *RGChatBackground(void) { return rgb(0xcfdce8); } // the website's chat page

@interface RGMessageCell ()
@property (nonatomic, strong) UIImageView *rgBubble;
@property (nonatomic, strong) UIImageView *rgTail;    // on the last bubble of a group
@property (nonatomic, strong) UIImageView *rgAvatar;  // the sender's circle (groups)
@property (nonatomic, strong) UILabel *rgName;
@property (nonatomic, strong) UILabel *rgText;
@property (nonatomic, strong) UILabel *rgTime;
@property (nonatomic, strong) UIImageView *rgTicks;
@property (nonatomic, strong) UILabel *rgPill;   // date lines and service messages
@property (nonatomic, strong) UIImageView *rgPillBack;
@end

@implementation RGMessageCell

// The time line in a bubble: "14:05", "edited 14:05", plus the clock or
// "!" for ours while sending / failed (sent ones get drawn ticks).
static NSString *timeText(NSDictionary *m) {
    NSString *t = [RGFormat timeOfDay:[m[@"date"] doubleValue]];
    if ([m[@"edited"] boolValue]) t = [@"edited " stringByAppendingString:t];
    if ([m[@"out"] boolValue]) {
        NSString *state = m[@"state"];
        if ([state isEqualToString:@"sending"]) t = [t stringByAppendingString:@" ◷"];
        else if ([state isEqualToString:@"failed"]) t = [t stringByAppendingString:@" !"];
    }
    return t;
}

+ (CGFloat)prepare:(NSMutableDictionary *)row width:(CGFloat)width {
    if (row[@"height"] && [row[@"width"] floatValue] == width) return [row[@"height"] floatValue];
    NSString *kind = row[@"kind"];
    CGFloat height;
    if ([kind isEqualToString:@"day"] || [kind isEqualToString:@"service"]) {
        NSString *text = row[@"text"];
        CGSize s = [text sizeWithFont:dayFont() constrainedToSize:CGSizeMake(width - 60, 200) lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat w = ceilf(s.width) + 16, h = ceilf(s.height) + 6;
        row[@"pill"] = [NSValue valueWithCGRect:CGRectMake(floorf((width - w) / 2), 6, w, h)];
        height = h + 12;
    } else {
        NSDictionary *m = row[@"msg"];
        NSString *text = [m[@"text"] length] ? m[@"text"] : @" ";
        NSString *time = timeText(m);
        CGFloat inner = kMaxBubble - 2 * kPadX;
        // Sent messages of ours: ticks after the time (11 or 15 pt + 3).
        NSInteger ticks = [m[@"out"] boolValue] && [m[@"state"] isEqualToString:@"sent"] ? ([m[@"read"] boolValue] ? 2 : 1) : 0;
        CGFloat ticksW = ticks ? (ticks == 2 ? 15 : 11) + 3 : 0;
        CGSize timeSize = CGSizeMake(ceilf([time sizeWithFont:timeFont()].width) + ticksW, 13);
        row[@"ticks"] = @(ticks);
        CGSize oneLine = [text sizeWithFont:textFont()];
        CGSize textSize = [text sizeWithFont:textFont() constrainedToSize:CGSizeMake(inner, 10000) lineBreakMode:NSLineBreakByWordWrapping];
        BOOL single = oneLine.width <= inner && textSize.height <= oneLine.height + 1 && [text rangeOfString:@"\n"].location == NSNotFound;
        CGFloat nameH = 0, nameW = 0;
        if ([row[@"name"] boolValue]) {
            nameH = 17;
            nameW = MIN(inner, ceilf([m[@"sender"] sizeWithFont:nameFont()].width));
        }
        CGFloat bw, bh, textW = ceilf(textSize.width), textH = ceilf(textSize.height);
        if (single && oneLine.width + 8 + timeSize.width <= inner) {
            // The time fits beside the text, on the same line.
            bw = ceilf(oneLine.width) + 8 + ceilf(timeSize.width);
            bh = textH;
        } else {
            // The time on a line of its own, at the bottom right.
            bw = MAX(textW, ceilf(timeSize.width));
            bh = textH + 14;
        }
        bw = MAX(bw, nameW) + 2 * kPadX;
        bh += nameH + 2 * kPadY;
        BOOL out = [m[@"out"] boolValue];
        // Groups: others' bubbles move right of the sender's circle, which
        // sits beside the last bubble of a group (like the website's 40 px).
        BOOL withAvatar = [row[@"avatar"] boolValue] && !out;
        CGFloat x = out ? width - kSide - bw : kSide + (withAvatar ? kAvatar + 6 : 0);
        if (withAvatar) bw = MIN(bw, width - x - kSide - 30);
        CGFloat top = [row[@"first"] boolValue] ? 6 : 2;
        CGRect bubble = CGRectMake(x, top, bw, bh);
        row[@"bubble"] = [NSValue valueWithCGRect:bubble];
        row[@"nameFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY, bw - 2 * kPadX, nameH)];
        row[@"textFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY + nameH, textW, textH)];
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(x + bw - kPadX - ceilf(timeSize.width), top + bh - kPadY - 13, ceilf(timeSize.width), 13)];
        row[@"time"] = time;
        height = top + bh + ([row[@"last"] boolValue] ? 4 : 0);
        if (withAvatar && [row[@"last"] boolValue])
            row[@"avatarFrame"] = [NSValue valueWithCGRect:CGRectMake(kSide - 6, top + bh - kAvatar, kAvatar, kAvatar)];
    }
    row[@"height"] = @(height);
    row[@"width"] = @(width);
    return height;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = RGChatBackground();
        self.contentView.backgroundColor = RGChatBackground();
        _rgBubble = [[UIImageView alloc] init];
        _rgTail = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 7, 12)];
        _rgAvatar = [[UIImageView alloc] init];
        _rgPillBack = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[UIColor colorWithRed:0.45 green:0.55 blue:0.64 alpha:0.55]]];
        _rgName = [self label:nameFont()];
        _rgText = [self label:textFont()];
        _rgText.numberOfLines = 0;
        _rgText.lineBreakMode = NSLineBreakByWordWrapping;
        _rgText.textColor = [UIColor blackColor];
        _rgTime = [self label:timeFont()];
        _rgTicks = [[UIImageView alloc] init];
        _rgPill = [self label:dayFont()];
        _rgPill.textColor = [UIColor whiteColor];
        _rgPill.textAlignment = NSTextAlignmentCenter;
        _rgPill.numberOfLines = 0;
        _rgPill.backgroundColor = [UIColor clearColor];
        for (UIView *v in @[_rgAvatar, _rgBubble, _rgTail, _rgName, _rgText, _rgTime, _rgTicks, _rgPillBack, _rgPill]) [self.contentView addSubview:v];
    }
    return self;
}

- (UILabel *)label:(UIFont *)font {
    UILabel *l = [[UILabel alloc] init];
    l.font = font;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

- (void)showRow:(NSDictionary *)row {
    BOOL pill = ![row[@"kind"] isEqualToString:@"msg"];
    self.rgPill.hidden = self.rgPillBack.hidden = !pill;
    self.rgBubble.hidden = self.rgText.hidden = self.rgTime.hidden = self.rgName.hidden = pill;
    self.rgTicks.hidden = YES;
    self.rgTail.hidden = YES;
    self.rgAvatar.hidden = YES;
    if (pill) {
        CGRect r = [row[@"pill"] CGRectValue];
        self.rgPillBack.frame = r;
        self.rgPill.frame = CGRectInset(r, 8, 3);
        self.rgPill.text = row[@"text"];
        return;
    }
    NSDictionary *m = row[@"msg"];
    BOOL out = [m[@"out"] boolValue];
    BOOL first = [row[@"first"] boolValue], last = [row[@"last"] boolValue];
    CGRect bubble = [row[@"bubble"] CGRectValue];
    self.rgBubble.image = [RGFormat bubbleImageOut:out first:first last:last];
    self.rgBubble.frame = bubble;
    if (last) {
        // The tail at the bubble's square bottom corner (above its 1 px edge).
        self.rgTail.image = [RGFormat tailImageOut:out];
        self.rgTail.frame = CGRectMake(out ? CGRectGetMaxX(bubble) : bubble.origin.x - 7, CGRectGetMaxY(bubble) - 13, 7, 12);
        self.rgTail.hidden = NO;
    }
    if (row[@"avatarFrame"]) {
        self.rgAvatar.image = [RGFormat avatarForTitle:m[@"sender"] colorId:(m[@"senderColor"] ? [m[@"senderColor"] integerValue] : -1)
            chatId:[m[@"senderId"] longLongValue] saved:NO side:kAvatar];
        self.rgAvatar.frame = [row[@"avatarFrame"] CGRectValue];
        self.rgAvatar.hidden = NO;
    }
    self.rgText.text = [m[@"text"] length] ? m[@"text"] : @" ";
    self.rgText.frame = [row[@"textFrame"] CGRectValue];
    UIColor *timeColor = [m[@"state"] isEqualToString:@"failed"] ? rgb(0xd9383a) : out ? rgb(0x5aa64b) : rgb(0x95a3b0);
    self.rgTime.text = row[@"time"];
    self.rgTime.textColor = timeColor;
    CGRect tf = [row[@"timeFrame"] CGRectValue];
    NSInteger ticks = [row[@"ticks"] integerValue];
    if (ticks) {
        CGFloat tw = ticks == 2 ? 15 : 11;
        self.rgTime.frame = CGRectMake(tf.origin.x, tf.origin.y, tf.size.width - tw - 3, tf.size.height);
        static UIImage *one, *two;
        if (!one) {
            one = [RGFormat ticksImage:NO color:rgb(0x5fa958)];
            two = [RGFormat ticksImage:YES color:rgb(0x5fa958)];
        }
        self.rgTicks.image = ticks == 2 ? two : one;
        self.rgTicks.frame = CGRectMake(CGRectGetMaxX(tf) - tw, tf.origin.y + 2, tw, 10);
        self.rgTicks.hidden = NO;
    } else {
        self.rgTime.frame = tf;
    }
    self.rgName.hidden = ![row[@"name"] boolValue];
    if (!self.rgName.hidden) {
        self.rgName.text = m[@"sender"];
        self.rgName.textColor = [RGFormat accentColor:(m[@"senderColor"] ? [m[@"senderColor"] integerValue] : -1) chatId:[m[@"senderId"] longLongValue]];
        self.rgName.frame = [row[@"nameFrame"] CGRectValue];
    }
}

@end
