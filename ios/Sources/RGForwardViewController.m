#import "RGLang.h"
#import "RGForwardViewController.h"
#import "RGTheme.h"
#import "RGChatCell.h"
#import "RGAPI.h"

@interface RGForwardViewController () <UISearchBarDelegate>
@property (nonatomic, strong) NSArray *rgChats;      // shown
@property (nonatomic, strong) NSArray *rgAll;        // the list without a search
@property (nonatomic, copy) NSString *rgQuery;
@property (nonatomic, assign) NSInteger rgSeq;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
// 1.13.2: folder tabs (All + the folders), each list kept once loaded.
@property (nonatomic, strong) NSArray *rgFolders;         // [{ id, name }]
@property (nonatomic, assign) long long rgFolder;         // 0 = All
@property (nonatomic, strong) NSMutableDictionary *rgLists;   // folder id -> chats
@property (nonatomic, strong) UISearchBar *rgSearch;
@property (nonatomic, strong) UIScrollView *rgTabs;
@property (nonatomic, strong) UIView *rgHead;   // search + tabs, kept at the top over a spacer
@end

@implementation RGForwardViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = RGL(@"Forward to...");
        _rgChats = @[];
    }
    return self;
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = kRGChatRowHeight;
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancel)];
    // Search (1.6.1): the list filtered at once, then Telegram's search
    // (archived chats and ones not loaded too).
    UISearchBar *search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    search.placeholder = RGL(@"Search");
    search.delegate = self;
    search.autocorrectionType = UITextAutocorrectionTypeNo;
    RGStyleSearchBar(search);
    self.rgSearch = search;
    self.rgLists = [NSMutableDictionary dictionary];
    self.tableView.tableHeaderView = search;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    spin.center = CGPointMake(self.view.bounds.size.width / 2, 60);
    spin.hidesWhenStopped = YES;
    [self.tableView addSubview:spin];
    [spin startAnimating];
    self.rgSpinner = spin;
    __weak RGForwardViewController *weakSelf = self;
    [[RGAPI shared] get:@"/api/v1/forward-targets" done:^(NSInteger status, id json, NSString *error) {
        RGForwardViewController *me = weakSelf;
        if (!me) return;
        [me.rgSpinner stopAnimating];
        NSArray *chats = [json isKindOfClass:[NSDictionary class]] && [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : nil;
        if (!chats) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't load your chats.") delegate:nil
                cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        me.rgLists[@0] = chats;
        NSArray *folders = [json[@"folders"] isKindOfClass:[NSArray class]] ? json[@"folders"] : @[];
        if (folders.count) { me.rgFolders = folders; [me buildTabs]; }
        if (me.rgFolder) return;
        me.rgAll = chats;
        if (!me.rgQuery.length) { me.rgChats = chats; [me.tableView reloadData]; }
    }];
}

// The tabs under the search bar (like the chat list's).
- (void)buildTabs {
    CGFloat w = self.view.bounds.size.width;
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 44 + 36)];
    head.backgroundColor = RGColor(0xf7f7f7, 0x1e252d);
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    // (The table takes its old header out of whatever holds it: the bar
    // goes in only after that, and the header is an empty spacer.)
    BOOL typing = self.rgSearch.isFirstResponder;
    self.tableView.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 44 + 36)];
    self.rgSearch.frame = CGRectMake(0, 0, w, 44);
    self.rgSearch.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [head addSubview:self.rgSearch];
    if (typing) [self.rgSearch becomeFirstResponder];
    UIScrollView *tabs = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 44, w, 36)];
    tabs.showsHorizontalScrollIndicator = NO;
    tabs.scrollsToTop = NO;
    [head addSubview:tabs];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 44 + 35, w, 1)];
    line.backgroundColor = RGColor(0xd9d9d9, 0x2a323c);
    [head addSubview:line];
    self.rgTabs = tabs;
    self.rgSpinner.center = CGPointMake(w / 2, 44 + 36 + 30);
    self.rgHead = head;
    [self.tableView addSubview:head];
    [self placeHead];
    [self showTabs];
}

// The search bar and tabs stay at the top (1.13.2), over the rows.
- (void)placeHead {
    if (!self.rgHead) return;
    UITableView *t = self.tableView;
    CGRect f = self.rgHead.frame;
    f.origin.y = MAX(0, t.contentOffset.y + t.contentInset.top);
    f.size.width = t.bounds.size.width;
    self.rgHead.frame = f;
    [t bringSubviewToFront:self.rgHead];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self placeHead];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self placeHead];
}

- (void)showTabs {
    UIScrollView *tabs = self.rgTabs;
    for (UIView *v in [tabs.subviews copy]) [v removeFromSuperview];
    NSMutableArray *all = [NSMutableArray arrayWithObject:@{ @"id": @0, @"name": RGL(@"All") }];
    [all addObjectsFromArray:self.rgFolders ?: @[]];
    CGFloat x = 6;
    UIColor *blue = RGColor(0x2481cc, 0x6fb0f0);
    for (NSDictionary *f in all) {
        BOOL on = [f[@"id"] longLongValue] == self.rgFolder;
        NSString *name = [f[@"name"] isKindOfClass:[NSString class]] ? f[@"name"] : @"";
        UIFont *font = on ? [UIFont boldSystemFontOfSize:14] : [UIFont systemFontOfSize:14];
        CGFloat tw = ceilf([name sizeWithFont:font].width) + 24;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 0, tw, 35);
        b.tag = (NSInteger)[f[@"id"] longLongValue];
        b.titleLabel.font = font;
        [b setTitle:name forState:UIControlStateNormal];
        [b setTitleColor:on ? blue : RGColor(0x7f8a95, 0x8a96a3) forState:UIControlStateNormal];
        [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tabs addSubview:b];
        if (on) {
            UIView *mark = [[UIView alloc] initWithFrame:CGRectMake(x + 8, 32, tw - 16, 3)];
            mark.backgroundColor = blue;
            mark.layer.cornerRadius = 1.5;
            [tabs addSubview:mark];
        }
        x += tw;
    }
    tabs.contentSize = CGSizeMake(x + 6, 36);
}

- (void)tabTapped:(UIButton *)b {
    long long folder = b.tag;
    if (folder == self.rgFolder) return;
    self.rgFolder = folder;
    [self showTabs];
    NSArray *kept = self.rgLists[@(folder)];
    self.rgAll = kept ?: @[];
    if (!self.rgQuery.length) { self.rgChats = self.rgAll; [self.tableView reloadData]; }
    else [self searchBar:self.rgSearch textDidChange:self.rgSearch.text];
    if (kept) return;
    [self.rgSpinner startAnimating];
    [self.tableView bringSubviewToFront:self.rgSpinner];
    __weak RGForwardViewController *weakSelf = self;
    NSString *path = folder ? [NSString stringWithFormat:@"/api/v1/forward-targets?folder=%lld", folder] : @"/api/v1/forward-targets";
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGForwardViewController *me = weakSelf;
        if (!me) return;
        NSArray *chats = [json isKindOfClass:[NSDictionary class]] && [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : nil;
        if (!chats) { if (me.rgFolder == folder) [me.rgSpinner stopAnimating]; return; }
        me.rgLists[@(folder)] = chats;
        if (me.rgFolder != folder) return;
        [me.rgSpinner stopAnimating];
        me.rgAll = chats;
        if (!me.rgQuery.length) { me.rgChats = chats; [me.tableView reloadData]; }
    }];
}

- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    NSString *q = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    self.rgQuery = q;
    NSInteger seq = ++self.rgSeq;
    if (!q.length) {
        self.rgChats = self.rgAll ?: @[];
        [self.tableView reloadData];
        return;
    }
    // At once: the list's chats with a word of the name starting with it.
    NSMutableArray *found = [NSMutableArray array];
    NSStringCompareOptions opts = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    for (NSDictionary *c in self.rgAll ?: @[]) {
        NSString *title = [c[@"title"] isKindOfClass:[NSString class]] ? c[@"title"] : @"";
        BOOL match = NO;
        for (NSString *word in [title componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
            if (word.length >= q.length && [word compare:q options:opts range:NSMakeRange(0, q.length)] == NSOrderedSame) { match = YES; break; }
        }
        if (!match && [title rangeOfString:q options:opts].location == 0) match = YES;
        if (match) [found addObject:c];
    }
    self.rgChats = found;
    [self.tableView reloadData];
    // Then Telegram's (after a short pause in typing).
    NSString *esc = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)q, NULL,
        CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
    __weak RGForwardViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RGForwardViewController *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        [[RGAPI shared] get:[@"/api/v1/forward-targets?q=" stringByAppendingString:esc] done:^(NSInteger status, id json, NSString *error) {
            RGForwardViewController *me2 = weakSelf;
            if (!me2 || seq != me2.rgSeq) return;
            NSArray *chats = [json isKindOfClass:[NSDictionary class]] && [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : nil;
            if (!chats) return;
            me2.rgChats = chats;
            [me2.tableView reloadData];
        }];
    });
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [bar resignFirstResponder];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.rgSearch resignFirstResponder];
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgChats.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat"];
    if (!cell) cell = [[RGChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
    [cell showChat:self.rgChats[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.onPick) self.onPick(self.rgChats[indexPath.row]);
}

@end
