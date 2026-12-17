#import "RGGifViewer.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@interface RGGifViewer ()
@property (nonatomic, copy) NSString *rgFile;
@property (nonatomic, strong) AVPlayer *rgPlayer;
@property (nonatomic, strong) AVPlayerLayer *rgLayer;
@property (nonatomic, assign) BOOL rgStatusWasHidden;
@end

@implementation RGGifViewer

- (id)initWithFile:(NSString *)file {
    if ((self = [super init])) {
        _rgFile = [file copy];
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.rgPlayer pause];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:self.rgFile] options:nil];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    NSMutableArray *params = [NSMutableArray array];   // (silent, like in the bubble)
    for (AVAssetTrack *t in [asset tracksWithMediaType:AVMediaTypeAudio]) {
        AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t];
        [p setVolume:0 atTime:kCMTimeZero];
        [params addObject:p];
    }
    if (params.count) {
        AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
        mix.inputParameters = params;
        item.audioMix = mix;
    }
    self.rgPlayer = [AVPlayer playerWithPlayerItem:item];
    self.rgPlayer.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(looped) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    self.rgLayer = [AVPlayerLayer playerLayerWithPlayer:self.rgPlayer];
    self.rgLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    self.rgLayer.frame = self.view.bounds;
    [self.view.layer addSublayer:self.rgLayer];
    [self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
    [self.rgPlayer play];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.rgLayer.frame = self.view.bounds;
}

- (void)looped {
    [self.rgPlayer seekToTime:kCMTimeZero];
    [self.rgPlayer play];
}

- (void)close {
    [self.rgPlayer pause];
    [self dismissViewControllerAnimated:YES completion:nil];
}

// (iOS 6: the status bar is hidden by hand, like the photo viewer's.)
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIApplication *app = [UIApplication sharedApplication];
    self.rgStatusWasHidden = app.statusBarHidden;
    [app setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:self.rgStatusWasHidden withAnimation:UIStatusBarAnimationFade];
}
// (1.16.2: turns with the phone; the layer follows the view.)
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }

@end
