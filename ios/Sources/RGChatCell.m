#import "RGChatCell.h"
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGImages.h"

@interface RGChatCell ()
@property (nonatomic, strong) UIImageView *rgAvatar;
@property (nonatomic, copy) NSString *rgAvatarURL;
@property (nonatomic, strong) UIView *rgOnlineDot;
@property (nonatomic, strong) UILabel *rgTitle;
@property (nonatomic, strong) UILabel *rgTime;
@property (nonatomic, strong) UIImageView *rgTicks;
@property (nonatomic, strong) UILabel *rgPreview;
@property (nonatomic, strong) UIImageView *rgThumb;   // a photo / video's picture before the preview (0.3.3)
@property (nonatomic, copy) NSString *rgThumbURL;
@property (nonatomic, strong) UIButton *rgBadge;
@property (nonatomic, strong) UIButton *rgMention;
@property (nonatomic, strong) UIImageView *rgMute;   // after the name of a muted chat
@property (nonatomic, strong) UIImageView *rgPin;    // pinned, nothing unread
@property (nonatomic, assign) BOOL rgClear;          // labels see-through (row blue)
@end

static UIColor *gray(CGFloat v) { return [UIColor colorWithWhite:v alpha:1]; }
static UIColor *rowColor(void) { return RGColor(0xffffff, 0x1b2128); }   // (0.6.2: and dark)


@implementation RGChatCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        UIView *c = self.contentView;
        UIView *back = [[UIView alloc] init];
        back.backgroundColor = rowColor();
        self.backgroundView = back;
        _rgAvatar = [[UIImageView alloc] initWithFrame:CGRectMake(8, 9, 54, 54)];
        _rgOnlineDot = [[UIView alloc] initWithFrame:CGRectMake(48, 48, 14, 14)];
        _rgOnlineDot.backgroundColor = [UIColor colorWithRed:0.30 green:0.62 blue:0.95 alpha:1];
        _rgOnlineDot.layer.cornerRadius = 7;
        _rgOnlineDot.layer.borderWidth = 2;
        _rgOnlineDot.layer.borderColor = rowColor().CGColor;
        _rgTitle = [self label:[UIFont boldSystemFontOfSize:16] color:RGColor(0x000000, 0xe8eaed)];
        _rgTime = [self label:[UIFont systemFontOfSize:14] color:RGColor(0x8c8c8c, 0x8b96a2)];
        _rgTime.textAlignment = NSTextAlignmentRight;
        _rgTicks = [[UIImageView alloc] init];
        _rgPreview = [self label:[UIFont systemFontOfSize:14] color:RGColor(0x808080, 0x8b96a2)];
        _rgPreview.numberOfLines = 2;
        _rgBadge = [self pill];

        _rgMention = [self pill];
        [_rgMention setTitle:@"@" forState:UIControlStateNormal];
        [_rgMention setBackgroundImage:[RGFormat badgeImageWithColor:[UIColor colorWithRed:0.24 green:0.56 blue:0.90 alpha:1]] forState:UIControlStateNormal];
        _rgMute = [[UIImageView alloc] initWithImage:[RGFormat icon:@"mute" side:14 color:gray(0.62)]];
        _rgPin = [[UIImageView alloc] initWithImage:[RGFormat icon:@"pin" side:16 color:gray(0.62)]];
        [c addSubview:_rgMute];
        [c addSubview:_rgPin];
        _rgThumb = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 18, 18)];
        for (UIView *v in @[_rgAvatar, _rgOnlineDot, _rgTitle, _rgTime, _rgTicks, _rgPreview, _rgThumb, _rgBadge, _rgMention]) [c addSubview:v];
    }
    return self;
}

- (UILabel *)label:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = font;
    l.textColor = color;
    l.backgroundColor = rowColor(); // opaque: cheaper to scroll
    l.highlightedTextColor = [UIColor whiteColor];
    return l;
}

- (UIButton *)pill {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.userInteractionEnabled = NO;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 1, 6);
    return b;
}

// Labels are opaque white (cheaper to scroll) and clear while the row is
// blue. A tap turns the highlight off before it selects the row, and
// deselecting fades the blue out, so going back to white waits: else the
// labels flash as white boxes on the blue.
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [self updateLabels];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    [self updateLabels];
}

- (void)updateLabels {
    // (Only when it changes: rows are set unselected on every reuse.)
    BOOL blue = self.highlighted || self.selected;
    if (blue == self.rgClear && !blue) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(opaqueLabels) object:nil];
    if (blue) {
        self.rgClear = YES;
        for (UILabel *l in @[self.rgTitle, self.rgTime, self.rgPreview]) l.backgroundColor = [UIColor clearColor];
    } else {
        [self performSelector:@selector(opaqueLabels) withObject:nil afterDelay:0.5];
    }
}

- (void)opaqueLabels {
    if (self.highlighted || self.selected) return;
    self.rgClear = NO;
    for (UILabel *l in @[self.rgTitle, self.rgTime, self.rgPreview]) l.backgroundColor = rowColor();
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)showChat:(NSDictionary *)chat {
    long long chatId = [chat[@"id"] longLongValue];
    NSString *title = chat[@"title"];
    if (![title isKindOfClass:[NSString class]]) title = @"";
    NSInteger colorId = [chat[@"color"] isKindOfClass:[NSNumber class]] ? [chat[@"color"] integerValue] : -1;
    // Letters, then the chat's photo over them once it's here (0.3.0).
    NSString *url = [chat[@"photo"] isKindOfClass:[NSString class]] ? chat[@"photo"] : nil;
    self.rgAvatarURL = url;
    UIImage *pic = [RGImages cachedCircle:url side:54];
    self.rgAvatar.image = pic ?: [RGFormat avatarForTitle:title colorId:colorId chatId:chatId saved:[chat[@"saved"] boolValue] side:54];
    if (url.length && !pic) {
        __weak RGChatCell *weakSelf = self;
        [RGImages circle:url side:54 done:^(UIImage *image) {
            RGChatCell *me = weakSelf;
            if (image && me && [me.rgAvatarURL isEqualToString:url]) me.rgAvatar.image = image;
        }];
    }
    self.rgOnlineDot.hidden = ![chat[@"online"] boolValue];

    self.rgTitle.text = title;
    self.rgTime.text = [RGFormat listTime:[chat[@"date"] doubleValue]];
    static UIImage *one, *two;
    if (!one) {
        UIColor *green = [UIColor colorWithRed:0x47 / 255.0 green:0xb0 / 255.0 blue:0x4b / 255.0 alpha:1];
        one = [RGFormat ticksImage:NO color:green];
        two = [RGFormat ticksImage:YES color:green];
    }
    self.rgTicks.image = [chat[@"out"] boolValue] ? ([chat[@"read"] boolValue] ? two : one) : nil;

    // Preview: "Draft: ..." in red, else "Who: text".
    NSString *draft = [chat[@"draft"] isKindOfClass:[NSString class]] ? chat[@"draft"] : nil;
    NSString *who = [chat[@"who"] isKindOfClass:[NSString class]] ? chat[@"who"] : @"";
    NSString *text = [chat[@"preview"] isKindOfClass:[NSString class]] ? chat[@"preview"] : @"";
    // A photo or video: its 18 pt picture first (the minithumbnail, then
    // the smallest size), and the text starts after it (spaces as wide as
    // the picture: highlighted rows keep working, unlike attributed text).
    NSDictionary *thumb = !draft && [chat[@"thumb"] isKindOfClass:[NSDictionary class]] ? chat[@"thumb"] : nil;
    self.rgThumb.hidden = !thumb;
    self.rgThumbURL = nil;
    NSString *room = @"";
    if (thumb) {
        UIEdgeInsets corners = UIEdgeInsetsMake(3, 3, 3, 3);
        CGSize size = CGSizeMake(18, 18);
        NSString *src = [thumb[@"src"] isKindOfClass:[NSString class]] ? thumb[@"src"] : @"";
        UIImage *pic = [RGImages cachedPhoto:src size:size corners:corners];
        self.rgThumb.image = pic ?: [RGImages mini:thumb[@"mini"] size:size corners:corners];
        if (!pic && src.length) {
            self.rgThumbURL = src;
            __weak RGChatCell *weakSelf = self;
            [RGImages photo:src size:size corners:corners done:^(UIImage *image) {
                RGChatCell *me = weakSelf;
                if (image && me && [me.rgThumbURL isEqualToString:src]) me.rgThumb.image = image;
            }];
        }
        CGFloat space = [@" " sizeWithFont:self.rgPreview.font].width;
        NSUInteger n = (NSUInteger)ceilf(22 / MAX(space, 1.0f));
        room = [@"" stringByPaddingToLength:n withString:@" " startingAtIndex:0];
    }
    if (draft) {
        self.rgPreview.text = [@"Draft: " stringByAppendingString:draft];
    } else {
        self.rgPreview.text = [room stringByAppendingString:who.length ? [NSString stringWithFormat:@"%@: %@", who, text] : text];
    }
    self.rgPreview.textColor = draft ? [UIColor colorWithRed:0.86 green:0.24 blue:0.24 alpha:1] : RGColor(0x808080, 0x8b96a2);

    NSInteger unread = [chat[@"unread"] integerValue];
    BOOL muted = [chat[@"muted"] boolValue];
    self.rgBadge.hidden = NO;
    if (unread > 0) {
        static UIImage *blue, *grayPill;
        if (!blue) {
            blue = [RGFormat badgeImageWithColor:[UIColor colorWithRed:0.24 green:0.56 blue:0.90 alpha:1]];
            grayPill = [RGFormat badgeImageWithColor:gray(0.72)];
        }
        [self.rgBadge setTitle:unread > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)unread] forState:UIControlStateNormal];
        [self.rgBadge setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self.rgBadge setBackgroundImage:muted ? grayPill : blue forState:UIControlStateNormal];
    } else {
        self.rgBadge.hidden = YES;
    }
    self.rgMention.hidden = [chat[@"mentions"] integerValue] <= 0;
    self.rgPin.hidden = !(unread <= 0 && [chat[@"pinned"] boolValue]);
    self.rgMute.hidden = !muted;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat left = 72;
    CGSize timeSize = [self.rgTime.text sizeWithFont:self.rgTime.font];
    self.rgTime.frame = CGRectMake(w - 8 - timeSize.width, 9, timeSize.width, 18);
    CGSize tickSize = self.rgTicks.image ? self.rgTicks.image.size : CGSizeZero;
    self.rgTicks.frame = CGRectMake(CGRectGetMinX(self.rgTime.frame) - tickSize.width - (tickSize.width ? 4 : 0), 13, tickSize.width, tickSize.height);
    CGFloat titleRight = CGRectGetMinX(self.rgTicks.frame) - 6;
    // The name, then the mute icon right after it when muted.
    CGFloat titleW = titleRight - left - (self.rgMute.hidden ? 0 : 18);
    titleW = MIN(titleW, ceilf([self.rgTitle.text sizeWithFont:self.rgTitle.font].width));
    self.rgTitle.frame = CGRectMake(left, 8, titleW, 20);
    self.rgMute.frame = CGRectMake(CGRectGetMaxX(self.rgTitle.frame) + 4, 11, 14, 14);

    // Badges on the right of the preview's lines.
    CGFloat right = w - 8;
    if (!self.rgBadge.hidden) {
        CGSize s = [self.rgBadge sizeThatFits:CGSizeMake(80, 20)];
        CGFloat bw = MAX(20, s.width);
        self.rgBadge.frame = CGRectMake(right - bw, 38, bw, 20);
        right -= bw + 4;
    }
    if (!self.rgPin.hidden) {
        self.rgPin.frame = CGRectMake(right - 18, 40, 16, 16);
        right -= 22;
    }
    if (!self.rgMention.hidden) {
        self.rgMention.frame = CGRectMake(right - 20, 38, 20, 20);
        right -= 24;
    }
    // (Top-aligned: a UILabel centers its text vertically.)
    CGFloat pw = right - left - 4;
    CGSize ps = [self.rgPreview.text sizeWithFont:self.rgPreview.font constrainedToSize:CGSizeMake(pw, 36) lineBreakMode:NSLineBreakByTruncatingTail];
    self.rgPreview.frame = CGRectMake(left, 29, pw, MIN(36, ceilf(ps.height)));
    self.rgThumb.frame = CGRectMake(left, 29, 18, 18);
}

@end
