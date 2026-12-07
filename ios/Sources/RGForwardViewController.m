#import "RGForwardViewController.h"
#import "RGTheme.h"
#import "RGChatCell.h"
#import "RGAPI.h"

@interface RGForwardViewController ()
@property (nonatomic, strong) NSArray *rgChats;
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
    self.tableView.rowHeight = 72;
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancel)];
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
        me.rgChats = chats;
        [me.tableView reloadData];
    }];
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
