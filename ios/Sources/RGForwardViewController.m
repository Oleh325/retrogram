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
@end

@implementation RGForwardViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = @"Forward to...";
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
    search.placeholder = @"Search";
    search.delegate = self;
    search.autocorrectionType = UITextAutocorrectionTypeNo;
    RGStyleSearchBar(search);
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
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't load your chats." delegate:nil
                cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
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
    [self.tableView.tableHeaderView resignFirstResponder];
    for (UIView *v in self.tableView.tableHeaderView.subviews) [v resignFirstResponder];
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
