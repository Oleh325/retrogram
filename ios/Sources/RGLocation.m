#import "RGLocation.h"
#import <MapKit/MapKit.h>
#import <CoreLocation/CoreLocation.h>
#import "RGLang.h"
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGAPI.h"
#import "RGAccounts.h"

void RGOpenFailed(NSString *url);

// (1.15.0) Opens another app and checks it really went: iOS 6 can say
// yes to a link and still stay here. When the app is still in front
// after 1.5 s, `failed` runs.
static void RGOpenChecked(BOOL (^open)(void), void (^failed)(void)) {
    __block BOOL left = NO;
    id token = [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) { left = YES; }];
    BOOL ok = open();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((ok ? 1.5 : 0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] removeObserver:token];
        if (!left && failed) failed();
    });
}

void RGOpenInMaps(double lat, double lon, NSString *title) {
    // iOS 6's own way into Maps (MKMapItem), then maps.apple.com / maps://.
    CLLocationCoordinate2D c = CLLocationCoordinate2DMake(lat, lon);
    NSString *q = title.length ? title : [NSString stringWithFormat:@"%.6f,%.6f", lat, lon];
    NSString *escaped = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)q, NULL,
        CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8);
    NSString *url = [NSString stringWithFormat:@"http://maps.apple.com/?ll=%.6f,%.6f&q=%@", lat, lon, escaped];
    NSString *other = [NSString stringWithFormat:@"maps://?ll=%.6f,%.6f&q=%@", lat, lon, escaped];
    RGOpenChecked(^BOOL {
        MKPlacemark *mark = [[MKPlacemark alloc] initWithCoordinate:c addressDictionary:nil];
        MKMapItem *item = [[MKMapItem alloc] initWithPlacemark:mark];
        item.name = q;
        return [item openInMapsWithLaunchOptions:@{ MKLaunchOptionsMapCenterKey: [NSValue valueWithMKCoordinate:c] }];
    }, ^{
        RGOpenChecked(^BOOL { return [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url]]; }, ^{
            RGOpenChecked(^BOOL { return [[UIApplication sharedApplication] openURL:[NSURL URLWithString:other]]; }, ^{
                RGOpenFailed(url);
            });
        });
    });
}

void RGOpenGoogleMaps(double lat, double lon) {
    NSString *url = [NSString stringWithFormat:@"comgooglemaps://?q=%.6f,%.6f&center=%.6f,%.6f&zoom=16", lat, lon, lat, lon];
    NSString *plain = [NSString stringWithFormat:@"comgooglemaps://?q=%.6f,%.6f", lat, lon];
    RGOpenChecked(^BOOL { return [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url]]; }, ^{
        RGOpenChecked(^BOOL { return [[UIApplication sharedApplication] openURL:[NSURL URLWithString:plain]]; }, ^{
            RGOpenFailed(url);
        });
    });
}

// (1.15.0) iOS refused a maps link: said, with the link, rather than
// nothing happening.
void RGOpenFailed(NSString *url) {
    [[[UIAlertView alloc] initWithTitle:RGL(@"Couldn't open Maps") message:url ?: @""
        delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

static const CGFloat kRowH = 60;

#pragma mark - a place

@interface RGMapViewController () <UITableViewDataSource, UITableViewDelegate, UIActionSheetDelegate>
@property (nonatomic, strong) NSDictionary *rgPlace;
@property (nonatomic, strong) MKMapView *rgMap;
@property (nonatomic, strong) UITableView *rgTable;
@end

@implementation RGMapViewController

- (id)initWithPlace:(NSDictionary *)place {
    if ((self = [super init])) {
        _rgPlace = place;
        self.title = [place[@"live"] boolValue] ? RGL(@"Live Location") : RGL(@"Location");
    }
    return self;
}

- (BOOL)canStop { return [self.rgPlace[@"mine"] boolValue] && self.onStop; }

- (void)viewDidLoad {
    [super viewDidLoad];
    NSDictionary *p = self.rgPlace;
    CGRect b = self.view.bounds;
    self.view.backgroundColor = RGColor(0xffffff, 0x1c2229);
    CGFloat tableH = ([self canStop] ? 2 : 1) * kRowH;
    CLLocationCoordinate2D c = CLLocationCoordinate2DMake([p[@"lat"] doubleValue], [p[@"lon"] doubleValue]);
    MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - tableH)];
    map.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    map.showsUserLocation = YES;
    [map setRegion:MKCoordinateRegionMakeWithDistance(c, 1000, 1000) animated:NO];
    MKPointAnnotation *pin = [[MKPointAnnotation alloc] init];
    pin.coordinate = c;
    NSString *title = [p[@"title"] isKindOfClass:[NSString class]] && [p[@"title"] length] ? p[@"title"] : nil;
    NSString *address = [p[@"address"] isKindOfClass:[NSString class]] && [p[@"address"] length] ? p[@"address"] : nil;
    pin.title = title ?: self.title;
    pin.subtitle = address;
    [map addAnnotation:pin];
    [self.view addSubview:map];
    self.rgMap = map;
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0, b.size.height - tableH, b.size.width, tableH) style:UITableViewStylePlain];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    table.rowHeight = kRowH;
    table.scrollEnabled = NO;
    table.dataSource = self;
    table.delegate = self;
    table.backgroundColor = RGColor(0xffffff, 0x1c2229);
    table.separatorColor = RGColor(0xd9d9d9, 0x2f3944);
    [self.view addSubview:table];
    self.rgTable = table;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Done") style:UIBarButtonItemStyleDone
        target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[MKUserTrackingBarButtonItem alloc] initWithMapView:map];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // (The pin's title shows over it.)
    for (id<MKAnnotation> a in self.rgMap.annotations) if ([a isKindOfClass:[MKPointAnnotation class]]) [self.rgMap selectAnnotation:a animated:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) self.rgMap.showsUserLocation = NO;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self canStop] ? 2 : 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    cell.selectionStyle = UITableViewCellSelectionStyleGray;
    if (indexPath.row == 0) {
        cell.textLabel.text = RGL(@"Open in Maps");
        cell.textLabel.textColor = RGColor(0x3a84cf, 0x6fb0f0);
    } else {
        cell.textLabel.text = RGL(@"Stop Sharing Location");
        cell.textLabel.textColor = RGColor(0xd9443c, 0xf06a63);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = RGColor(0xffffff, 0x1c2229);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 1) { [self stop]; return; }
    // Which maps app (Google Maps when it's installed; its old iOS 6 app
    // knows comgooglemaps://).
    if (![[UIApplication sharedApplication] canOpenURL:[NSURL URLWithString:@"comgooglemaps://"]]) { [self openApple]; return; }
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    [sheet addButtonWithTitle:RGL(@"Open in Maps")];
    [sheet addButtonWithTitle:RGL(@"Open in Google Maps")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    [sheet showInView:self.view];
}

// (Once the sheet has gone: iOS may ignore opening another app while it
// still closes.)
- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index < 0 || index == sheet.cancelButtonIndex) return;
    BOOL google = [[sheet buttonTitleAtIndex:index] isEqualToString:RGL(@"Open in Google Maps")];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (google) [self openGoogle]; else [self openApple];
    });
}

- (void)openApple {
    NSDictionary *p = self.rgPlace;
    RGOpenInMaps([p[@"lat"] doubleValue], [p[@"lon"] doubleValue], [p[@"title"] isKindOfClass:[NSString class]] ? p[@"title"] : @"");
}

- (void)openGoogle {
    NSDictionary *p = self.rgPlace;
    RGOpenGoogleMaps([p[@"lat"] doubleValue], [p[@"lon"] doubleValue]);
}

- (void)stop {
    if (self.onStop) self.onStop();
    [self close];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - the picker

@interface RGLocationViewController () <MKMapViewDelegate, CLLocationManagerDelegate, UITableViewDataSource, UITableViewDelegate,
    UIActionSheetDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL rgSharing, rgPicked, rgCentered;
@property (nonatomic, strong) MKMapView *rgMap;
@property (nonatomic, strong) UIImageView *rgPin;
@property (nonatomic, strong) UITableView *rgTable;
@property (nonatomic, strong) CLLocationManager *rgManager;
@property (nonatomic, strong) CLLocation *rgHere;
@end


@implementation RGLocationViewController

- (id)initSharing:(BOOL)sharing {
    if ((self = [super init])) {
        _rgSharing = sharing;
        self.title = RGL(@"Location");
    }
    return self;
}

// Our pin (drawn: no map artwork of Apple's in the app), its tip at the
// bottom middle.
+ (UIImage *)pinImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 36), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(13, 35)];
    [p addCurveToPoint:CGPointMake(2, 13) controlPoint1:CGPointMake(13, 35) controlPoint2:CGPointMake(2, 21)];
    [p addArcWithCenter:CGPointMake(13, 13) radius:11 startAngle:M_PI endAngle:0 clockwise:YES];
    [p addCurveToPoint:CGPointMake(13, 35) controlPoint1:CGPointMake(24, 21) controlPoint2:CGPointMake(13, 35)];
    [p closePath];
    [[RGFormat hex:0xe0453a] setFill];
    [p fill];
    [[RGFormat hex:0xa52a22] setStroke];
    p.lineWidth = 1.2;
    [p stroke];
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.8, 8.8, 8.4, 8.4)] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CGRect b = self.view.bounds;
    self.view.backgroundColor = RGColor(0xffffff, 0x1c2229);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Cancel") style:UIBarButtonItemStyleBordered
        target:self action:@selector(cancel)];
    CGFloat tableH = 2 * kRowH;
    MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - tableH)];
    map.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    map.delegate = self;
    map.showsUserLocation = YES;
    [self.view addSubview:map];
    self.rgMap = map;
    // A move by the user (not the map following the phone): a place is picked.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mapTouched:)];
    pan.delegate = self;
    [map addGestureRecognizer:pan];
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(mapTouched:)];
    pinch.delegate = self;
    [map addGestureRecognizer:pinch];
    self.navigationItem.rightBarButtonItem = [[MKUserTrackingBarButtonItem alloc] initWithMapView:map];

    UIImageView *pin = [[UIImageView alloc] initWithImage:[RGLocationViewController pinImage]];
    pin.hidden = YES;
    pin.userInteractionEnabled = NO;
    [self.view addSubview:pin];
    self.rgPin = pin;

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0, b.size.height - tableH, b.size.width, tableH) style:UITableViewStylePlain];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    table.rowHeight = kRowH;
    table.scrollEnabled = NO;
    table.dataSource = self;
    table.delegate = self;
    table.backgroundColor = RGColor(0xffffff, 0x1c2229);
    table.separatorColor = RGColor(0xd9d9d9, 0x2f3944);
    [self.view addSubview:table];
    self.rgTable = table;

    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (![CLLocationManager locationServicesEnabled] || status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        [self noAccess];
    } else {
        CLLocationManager *manager = [[CLLocationManager alloc] init];
        manager.delegate = self;
        manager.desiredAccuracy = kCLLocationAccuracyBest;
        [manager startUpdatingLocation];
        self.rgManager = manager;
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect m = self.rgMap.frame;
    // (The tip on the map's middle.)
    self.rgPin.center = CGPointMake(CGRectGetMidX(m), CGRectGetMidY(m) - self.rgPin.bounds.size.height / 2);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) {
        [self.rgManager stopUpdatingLocation];
        self.rgMap.showsUserLocation = NO;
    }
}

- (void)dealloc {
    [_rgManager stopUpdatingLocation];
    _rgManager.delegate = nil;
    _rgMap.delegate = nil;
}

- (void)noAccess {
    [[[UIAlertView alloc] initWithTitle:nil
        message:RGL(@"Retrogram needs access to your location so that you can share it with your contacts.\n\nPlease go to your device's settings > Privacy > Location Services and set Retrogram to ON.")
        delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)mapTouched:(UIGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || self.rgPicked) return;
    self.rgPicked = YES;
    self.rgPin.hidden = NO;
    [self.rgTable reloadData];
}

- (void)mapView:(MKMapView *)mapView didChangeUserTrackingMode:(MKUserTrackingMode)mode animated:(BOOL)animated {
    // (The tracking button: back to the phone's own place.)
    if (mode == MKUserTrackingModeNone || !self.rgPicked) return;
    self.rgPicked = NO;
    self.rgPin.hidden = YES;
    [self.rgTable reloadData];
}

- (void)mapView:(MKMapView *)mapView regionDidChangeAnimated:(BOOL)animated {
    if (self.rgPicked) [self.rgTable reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations {
    CLLocation *here = [locations lastObject];
    if (!here || here.horizontalAccuracy < 0) return;
    self.rgHere = here;
    if (!self.rgCentered && !self.rgPicked) {
        self.rgCentered = YES;
        [self.rgMap setRegion:MKCoordinateRegionMakeWithDistance(here.coordinate, 800, 800) animated:NO];
    }
    if (!self.rgPicked) [self.rgTable reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    if (error.code == kCLErrorDenied) { [manager stopUpdatingLocation]; [self noAccess]; }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 2; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"loc"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"loc"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    }
    cell.textLabel.textColor = RGColor(0x3a84cf, 0x6fb0f0);
    cell.detailTextLabel.textColor = RGColor(0x8a8a8a, 0x8b96a2);
    cell.selectionStyle = UITableViewCellSelectionStyleGray;
    if (indexPath.row == 0) {
        if (self.rgPicked) {
            CLLocationCoordinate2D c = self.rgMap.centerCoordinate;
            cell.textLabel.text = RGL(@"Send This Location");
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.5f, %.5f", c.latitude, c.longitude];
        } else {
            cell.textLabel.text = RGL(@"Send My Current Location");
            cell.detailTextLabel.text = self.rgHere
                ? [NSString stringWithFormat:RGL(@"Accurate to %@"), [NSString stringWithFormat:@"%ld m", (long)lround(self.rgHere.horizontalAccuracy)]]
                : RGL(@"Locating...");
            if (!self.rgHere) cell.textLabel.textColor = RGColor(0x8a8a8a, 0x8b96a2);
        }
    } else if (self.rgSharing) {
        cell.textLabel.text = RGL(@"Stop Sharing Location");
        cell.textLabel.textColor = RGColor(0xd9443c, 0xf06a63);
        cell.detailTextLabel.text = RGL(@"You're sharing your live location in this chat");
    } else {
        cell.textLabel.text = RGL(@"Share My Live Location for...");
        cell.detailTextLabel.text = RGL(@"Updated in real time as you move");
        if (!self.rgHere) cell.textLabel.textColor = RGColor(0x8a8a8a, 0x8b96a2);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = RGColor(0xffffff, 0x1c2229);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 0) {
        if (self.rgPicked) {
            CLLocationCoordinate2D c = self.rgMap.centerCoordinate;
            if (self.onSend) self.onSend(c.latitude, c.longitude, 0, 0);
        } else if (self.rgHere) {
            if (self.onSend) self.onSend(self.rgHere.coordinate.latitude, self.rgHere.coordinate.longitude, self.rgHere.horizontalAccuracy, 0);
        }
        return;
    }
    if (self.rgSharing) { if (self.onStop) self.onStop(); return; }
    if (!self.rgHere) return;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Choose for how long people in this chat will see your accurate location.")
        delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    [sheet addButtonWithTitle:RGL(@"For 15 minutes")];
    [sheet addButtonWithTitle:RGL(@"For 1 hour")];
    [sheet addButtonWithTitle:RGL(@"For 8 hours")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    [sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index < 0 || index == sheet.cancelButtonIndex || !self.rgHere) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    NSInteger live = [title isEqualToString:RGL(@"For 15 minutes")] ? 900 : [title isEqualToString:RGL(@"For 1 hour")] ? 3600
        : [title isEqualToString:RGL(@"For 8 hours")] ? 28800 : 0;
    if (!live) return;
    CLLocation *here = self.rgHere;
    if (self.onSend) self.onSend(here.coordinate.latitude, here.coordinate.longitude, here.horizontalAccuracy, live);
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - live locations

static NSString * const kLiveKey = @"RGLiveLocations";
static const NSTimeInterval kLiveEvery = 30;

@interface RGLiveLocation () <CLLocationManagerDelegate>
@property (nonatomic, strong) CLLocationManager *rgManager;
@property (nonatomic, strong) NSMutableArray *rgEntries;   // { account, chat, msg, until, sent }
@property (nonatomic, strong) CLLocation *rgLast;
@property (nonatomic, strong) NSMutableSet *rgPosting;     // "chat:msg" being sent now
@end

@implementation RGLiveLocation

+ (RGLiveLocation *)shared {
    static RGLiveLocation *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ one = [[RGLiveLocation alloc] init]; });
    return one;
}

- (id)init {
    if ((self = [super init])) {
        _rgEntries = [NSMutableArray array];
        _rgPosting = [NSMutableSet set];
        for (NSDictionary *e in [[NSUserDefaults standardUserDefaults] arrayForKey:kLiveKey] ?: @[])
            if ([e isKindOfClass:[NSDictionary class]]) [_rgEntries addObject:[e mutableCopy]];
    }
    return self;
}

- (void)save {
    [[NSUserDefaults standardUserDefaults] setObject:self.rgEntries forKey:kLiveKey];
}

- (NSString *)account { return [RGAccounts current] ?: @""; }

// The current account's entries (others wait until it's live again).
- (NSArray *)mine {
    NSString *account = [self account];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSMutableArray *out = [NSMutableArray array];
    for (NSMutableDictionary *e in [self.rgEntries copy]) {
        if ([e[@"until"] doubleValue] < now) { [self.rgEntries removeObject:e]; continue; }   // (ended by itself)
        if ([e[@"account"] isEqual:account]) [out addObject:e];
    }
    return out;
}

- (void)resume {
    [self save];
    if (![self mine].count) {
        [self.rgManager stopUpdatingLocation];
        return;
    }
    if (!self.rgManager) {
        CLLocationManager *manager = [[CLLocationManager alloc] init];
        manager.delegate = self;
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters;
        manager.distanceFilter = 15;
        manager.activityType = CLActivityTypeOther;
        manager.pausesLocationUpdatesAutomatically = NO;   // (it ends by itself: at most 8 hours)
        self.rgManager = manager;
    }
    [self.rgManager startUpdatingLocation];
}

- (void)start:(long long)chatId message:(long long)messageId until:(NSTimeInterval)until {
    if (!chatId || !messageId) return;
    [self.rgEntries addObject:[@{ @"account": [self account], @"chat": @(chatId), @"msg": @(messageId), @"until": @(until), @"sent": @0 } mutableCopy]];
    [self resume];
}

- (void)drop:(long long)chatId message:(long long)messageId {
    for (NSDictionary *e in [self.rgEntries copy])
        if ([e[@"chat"] longLongValue] == chatId && (!messageId || [e[@"msg"] longLongValue] == messageId)) [self.rgEntries removeObject:e];
    [self resume];
}

- (void)stop:(long long)chatId message:(long long)messageId {
    [self drop:chatId message:messageId];
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/location/live", chatId]
        fields:@{ @"msg": @(messageId), @"stop": @"1" } done:^(NSInteger status, id json, NSString *error) {}];
}

- (void)stopChat:(long long)chatId {
    for (NSDictionary *e in [self mine]) if ([e[@"chat"] longLongValue] == chatId) [self stop:chatId message:[e[@"msg"] longLongValue]];
}

- (BOOL)isSharingIn:(long long)chatId {
    for (NSDictionary *e in [self mine]) if ([e[@"chat"] longLongValue] == chatId) return YES;
    return NO;
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations {
    CLLocation *here = [locations lastObject];
    if (!here || here.horizontalAccuracy < 0) return;
    self.rgLast = here;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSArray *mine = [self mine];
    if (!mine.count) { [self resume]; return; }
    for (NSMutableDictionary *e in mine) {
        if (now - [e[@"sent"] doubleValue] < kLiveEvery) continue;
        [self post:e];
    }
}

- (void)post:(NSMutableDictionary *)e {
    CLLocation *here = self.rgLast;
    long long chat = [e[@"chat"] longLongValue], msg = [e[@"msg"] longLongValue];
    NSString *key = [NSString stringWithFormat:@"%lld:%lld", chat, msg];
    if (!here || [self.rgPosting containsObject:key]) return;
    [self.rgPosting addObject:key];
    e[@"sent"] = @([[NSDate date] timeIntervalSince1970]);
    [self save];
    NSMutableDictionary *fields = [@{ @"msg": @(msg), @"lat": [NSString stringWithFormat:@"%.6f", here.coordinate.latitude],
        @"lon": [NSString stringWithFormat:@"%.6f", here.coordinate.longitude],
        @"accuracy": @(lround(MAX(0, here.horizontalAccuracy))) } mutableCopy];
    if (here.course >= 0) fields[@"heading"] = @(MAX(1, lround(here.course)));
    // (A background task: the post finishes when the phone is locked.)
    UIApplication *app = [UIApplication sharedApplication];
    __block UIBackgroundTaskIdentifier task = [app beginBackgroundTaskWithExpirationHandler:^{
        [app endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
    }];
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/location/live", chat] fields:fields done:^(NSInteger status, id json, NSString *error) {
        [self.rgPosting removeObject:key];
        // (Ended, deleted or not ours any more: stopped here too.)
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"done"] boolValue]) [self drop:chat message:msg];
        // (Not sent: tried with the next move.)
        else if (status == 0 || status >= 300) { e[@"sent"] = @0; [self save]; }
        if (task != UIBackgroundTaskInvalid) { [app endBackgroundTask:task]; task = UIBackgroundTaskInvalid; }
    }];
}

@end
