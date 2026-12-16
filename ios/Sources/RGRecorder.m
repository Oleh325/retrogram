#import "RGLang.h"
#import "RGRecorder.h"
#import <AVFoundation/AVFoundation.h>
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGMedia.h"

NSString * const RGRecordingStarted = @"RGRecordingStarted";
NSString * const RGRecordingEnded = @"RGRecordingEnded";

static const NSTimeInterval kVoiceMax = 30 * 60, kNoteMax = 60, kShortest = 1;
static const CGFloat kCancelAt = 110, kLockAt = 70, kCircle = 240, kZoomMax = 3;

@interface RGRecorder () <AVCaptureFileOutputRecordingDelegate>
@property (nonatomic, copy) void (^rgDone)(NSString *, NSTimeInterval, UIImage *);
@property (nonatomic, weak) UIView *rgHost;
@property (nonatomic, assign) CGRect rgBar;
@property (nonatomic, assign) BOOL video;
@property (nonatomic, strong) NSString *rgFile;
@property (nonatomic, assign) BOOL rgLocked, rgEnded, rgCancelled, rgStarted, rgHidden;
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, assign) NSTimeInterval rgLastTick;
// Voice
@property (nonatomic, strong) AVAudioRecorder *rgAudio;
// Video
@property (nonatomic, strong) AVCaptureSession *rgSession;
@property (nonatomic, strong) AVCaptureMovieFileOutput *rgMovie;
@property (nonatomic, strong) dispatch_queue_t rgQueue;
@property (nonatomic, strong) AVCaptureDeviceInput *rgVideoInput;
@property (nonatomic, assign) BOOL rgBack, rgSwitching;   // the back camera; switching to the other one
@property (nonatomic, strong) NSMutableArray *rgSegments;  // pieces recorded (a switch starts a new one)
@property (nonatomic, assign) NSTimeInterval rgDoneTime;   // their length together
@property (nonatomic, strong) UIButton *rgFlip;
@property (nonatomic, strong) NSMutableArray *rgLevels;    // the voice's level, 20 a second
@property (nonatomic, strong) NSMutableString *rgWhy;
@property (nonatomic, assign) BOOL rgRetried;
@property (nonatomic, assign) NSTimeInterval rgStopAt;   // how long it was when it stopped
// Zoom (1.12.1): pinching the circle. iOS 6's cameras can't zoom a movie
// (videoZoomFactor is iOS 7; scale-and-crop is for stills), so unless the
// connection allows it, the steps go to the server, which zooms.
@property (nonatomic, assign) CGFloat rgZoom, rgZoomAtPinch;
@property (nonatomic, strong) NSMutableArray *rgZoomSteps;   // [seconds, factor]
@property (nonatomic, strong) CALayer *rgPreviewClip;
@property (nonatomic, strong) AVCaptureVideoPreviewLayer *rgPreview;
// What shows
@property (nonatomic, strong) UIView *rgStrip, *rgDot, *rgDim, *rgCircleBox, *rgLock, *rgPulse;
@property (nonatomic, assign) CGFloat rgLevel;   // the voice's loudness, smoothed (0-1)
@property (nonatomic, strong) UILabel *rgTime, *rgSlide;
@property (nonatomic, strong) UIButton *rgCancelButton, *rgBig;
@property (nonatomic, strong) CAShapeLayer *rgRing;
@end

@implementation RGRecorder

- (id)initVideo:(BOOL)video host:(UIView *)host bar:(CGRect)bar
           done:(void (^)(NSString *, NSTimeInterval, UIImage *))done {
    if ((self = [super init])) {
        _video = video;
        _rgHost = host;
        _rgBar = bar;
        _rgDone = [done copy];
        _rgSegments = [NSMutableArray array];
        _rgZoom = 1;
        _rgZoomSteps = [NSMutableArray array];
        _rgLevels = [NSMutableArray array];
        _rgBack = video && [[NSUserDefaults standardUserDefaults] boolForKey:@"RGRecordBackCamera"];
        _rgFile = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"rec-%.0f-%u.%@", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), video ? @"mov" : @"m4a"]];
    }
    return self;
}

#pragma mark - Recording

- (void)start {
    self.rgWhy = [NSMutableString string];
    [[RGMedia shared] stopAudio];
    // The chat's silent loops stop first; the session changes a moment
    // later, once they've let go.
    [[NSNotificationCenter defaultCenter] postNotificationName:RGRecordingStarted object:self];
    [self showUI];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.rgEnded) return;
        AVAudioSession *session = [AVAudioSession sharedInstance];
        NSError *e1 = nil, *e2 = nil;
        [session setCategory:AVAudioSessionCategoryPlayAndRecord error:&e1];
        [session setActive:YES error:&e2];
        // (Why the microphone fails, for the log.)
        if (e1) [self.rgWhy appendFormat:@" category %ld", (long)e1.code];
        if (e2) [self.rgWhy appendFormat:@" active %ld", (long)e2.code];
        if (self.video) [self startVideo];
        else [self startVoice];
    });
    self.rgTimer = [NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.rgTimer forMode:NSRunLoopCommonModes];
}

- (void)startVoice {
    NSDictionary *settings = @{ AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @22050.0,
        AVNumberOfChannelsKey: @1, AVEncoderAudioQualityKey: @(AVAudioQualityMedium) };
    NSError *e = nil;
    self.rgAudio = [[AVAudioRecorder alloc] initWithURL:[NSURL fileURLWithPath:self.rgFile] settings:settings error:&e];
    if (e) [self.rgWhy appendFormat:@" init %ld", (long)e.code];
    self.rgAudio.meteringEnabled = YES;
    BOOL prepared = [self.rgAudio prepareToRecord];
    if (![self.rgAudio record]) {
        [self.rgWhy appendFormat:@" record%@ (%@)", prepared ? @"" : @" unprepared",
            [AVAudioSession sharedInstance].category ?: @"-"];
        // (Silent players looping in the chat as the session changes:
        // the first try can fail. Once more, a moment later.)
        self.rgAudio = nil;
        if (!self.rgRetried && !self.rgEnded) {
            self.rgRetried = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self.rgEnded) return;
                NSError *again = nil;
                [[AVAudioSession sharedInstance] setActive:YES error:&again];
                if (again) [self.rgWhy appendFormat:@" active2 %ld", (long)again.code];
                [self startVoice];
            });
            return;
        }
        NSLog(@"[rec] the microphone failed:%@", self.rgWhy);
        [self failed:RGL(@"The microphone couldn't be used.")];
        return;
    }
    if (self.rgRetried) NSLog(@"[rec] worked on the second try:%@", self.rgWhy);
    self.rgStarted = YES;
}

- (AVCaptureDeviceInput *)cameraInput:(BOOL)back {
    AVCaptureDevice *camera = nil;
    for (AVCaptureDevice *d in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo])
        if (d.position == (back ? AVCaptureDevicePositionBack : AVCaptureDevicePositionFront)) camera = d;
    if (!camera) camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    return camera ? [AVCaptureDeviceInput deviceInputWithDevice:camera error:NULL] : nil;
}

// The movie's connection: upright, and mirrored for the front camera
// (as the circle shows it).
- (void)setUpConnection {
    AVCaptureConnection *c = [self.rgMovie connectionWithMediaType:AVMediaTypeVideo];
    if (c.isVideoOrientationSupported) c.videoOrientation = AVCaptureVideoOrientationPortrait;
    if ([c respondsToSelector:@selector(setAutomaticallyAdjustsVideoMirroring:)]) c.automaticallyAdjustsVideoMirroring = NO;
    if (c.isVideoMirroringSupported) c.videoMirrored = !self.rgBack;
    if ([self cameraZooms:c]) c.videoScaleAndCropFactor = MIN(self.rgZoom, c.videoMaxScaleAndCropFactor);
}

- (BOOL)cameraZooms:(AVCaptureConnection *)c {
    return c && [c respondsToSelector:@selector(videoMaxScaleAndCropFactor)] && c.videoMaxScaleAndCropFactor >= 2;
}

- (void)pinched:(UIPinchGestureRecognizer *)g {
    if (!self.video || self.rgEnded) return;
    if (g.state == UIGestureRecognizerStateBegan) self.rgZoomAtPinch = self.rgZoom;
    // (Fingers off: back to no zoom, at once.)
    BOOL done = g.state != UIGestureRecognizerStateBegan && g.state != UIGestureRecognizerStateChanged;
    CGFloat z = done ? 1 : MAX(1, MIN(kZoomMax, self.rgZoomAtPinch * g.scale));
    if (fabsf(z - self.rgZoom) < 0.01f) return;
    self.rgZoom = z;
    [CATransaction begin];
    [CATransaction setDisableActions:!done];
    if (done) [CATransaction setAnimationDuration:0.15];
    self.rgPreview.affineTransform = CGAffineTransformMakeScale(z, z);
    [CATransaction commit];
    AVCaptureConnection *c = [self.rgMovie connectionWithMediaType:AVMediaTypeVideo];
    if ([self cameraZooms:c]) {
        CGFloat k = MIN(z, c.videoMaxScaleAndCropFactor);
        if (self.rgQueue) dispatch_async(self.rgQueue, ^{ c.videoScaleAndCropFactor = k; });
        return;
    }
    // The steps for the server: at most 10 a second, and 150 in all.
    NSTimeInterval t = [self elapsed];
    NSArray *last = self.rgZoomSteps.lastObject;
    if (last && (t - [last[0] doubleValue] < 0.1 || self.rgZoomSteps.count >= 150))
        self.rgZoomSteps[self.rgZoomSteps.count - 1] = @[last[0], @(z)];
    else [self.rgZoomSteps addObject:@[@(t), @(z)]];
}

- (NSString *)zoomSteps {
    BOOL zoomed = NO;
    for (NSArray *s in self.rgZoomSteps) if ([s[1] floatValue] > 1.01f) zoomed = YES;
    if (!zoomed) return nil;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSArray *s in self.rgZoomSteps) [parts addObject:[NSString stringWithFormat:@"%.2f:%.2f", [s[0] doubleValue], [s[1] doubleValue]]];
    return [parts componentsJoinedByString:@","];
}

- (NSURL *)nextSegment {
    NSString *path = [[self.rgFile stringByDeletingPathExtension] stringByAppendingFormat:@"-%u.mov", (unsigned)self.rgSegments.count];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    return [NSURL fileURLWithPath:path];
}

- (void)startVideo {
    AVCaptureDeviceInput *video = [self cameraInput:self.rgBack];
    AVCaptureDevice *mic = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
    AVCaptureDeviceInput *audio = mic ? [AVCaptureDeviceInput deviceInputWithDevice:mic error:NULL] : nil;
    if (!video) { [self failed:RGL(@"The camera couldn't be used.")]; return; }
    AVCaptureSession *s = [[AVCaptureSession alloc] init];
    if ([s canSetSessionPreset:AVCaptureSessionPreset640x480]) s.sessionPreset = AVCaptureSessionPreset640x480;
    if ([s canAddInput:video]) [s addInput:video];
    if (audio && [s canAddInput:audio]) [s addInput:audio];
    AVCaptureMovieFileOutput *movie = [[AVCaptureMovieFileOutput alloc] init];
    movie.maxRecordedDuration = CMTimeMakeWithSeconds(kNoteMax, 600);
    if ([s canAddOutput:movie]) [s addOutput:movie];
    self.rgSession = s;
    self.rgMovie = movie;
    self.rgVideoInput = video;
    [self setUpConnection];
    // The circle.
    AVCaptureVideoPreviewLayer *preview = [AVCaptureVideoPreviewLayer layerWithSession:s];
    preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    if (preview.connection.isVideoOrientationSupported) preview.connection.videoOrientation = AVCaptureVideoOrientationPortrait;
    // (In a round clip of its own: zooming scales the preview inside it.)
    CALayer *clip = [CALayer layer];
    clip.frame = self.rgCircleBox.bounds;
    clip.cornerRadius = kCircle / 2;
    clip.masksToBounds = YES;
    preview.frame = clip.bounds;
    [clip addSublayer:preview];
    [self.rgCircleBox.layer insertSublayer:clip atIndex:0];
    self.rgPreviewClip = clip;
    self.rgPreview = preview;
    // (Starting the camera blocks for a moment: not on the main thread.)
    self.rgQueue = dispatch_queue_create("rg.recorder", DISPATCH_QUEUE_SERIAL);
    NSURL *url = [self nextSegment];
    dispatch_async(self.rgQueue, ^{
        [s startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.rgEnded) return;
            [movie startRecordingToOutputFileURL:url recordingDelegate:self];
                    self.rgStarted = YES;
        });
    });
}

- (NSTimeInterval)elapsed {
    if (!self.rgStarted) return 0;
    if (self.video) {
        if (self.rgSwitching || !self.rgMovie.isRecording) return self.rgDoneTime;
        CMTime t = self.rgMovie.recordedDuration;
        return self.rgDoneTime + (CMTIME_IS_VALID(t) ? CMTimeGetSeconds(t) : 0);
    }
    return self.rgAudio.currentTime;
}

// How loud it is now, in dB (-160...0).
- (CGFloat)power {
    if (!self.rgStarted) return -160;
    if (!self.video) {
        [self.rgAudio updateMeters];
        return [self.rgAudio averagePowerForChannel:0];
    }
    AVCaptureConnection *c = [self.rgMovie connectionWithMediaType:AVMediaTypeAudio];
    CGFloat p = -160;
    for (AVCaptureAudioChannel *ch in c.audioChannels) p = MAX(p, ch.averagePowerLevel);
    return p;
}

// (1.12.0) Front <-> back, remembered for the next time. While recording,
// the piece so far ends and the next one starts with the other camera
// (a movie file output can't change cameras mid-file); they're joined at
// the end.
- (void)flip {
    if (!self.video || self.rgEnded || self.rgSwitching || !self.rgSession) return;
    self.rgBack = !self.rgBack;
    [[NSUserDefaults standardUserDefaults] setBool:self.rgBack forKey:@"RGRecordBackCamera"];
    if (self.rgMovie.isRecording) {
        CMTime t = self.rgMovie.recordedDuration;
        self.rgDoneTime += CMTIME_IS_VALID(t) ? CMTimeGetSeconds(t) : 0;
        self.rgSwitching = YES;
        [self.rgMovie stopRecording];   // (the delegate goes on)
    } else {
        dispatch_async(self.rgQueue, ^{ [self swapCamera]; });
    }
}

// (On rgQueue.)
- (void)swapCamera {
    AVCaptureDeviceInput *next = [self cameraInput:self.rgBack];
    AVCaptureSession *s = self.rgSession;
    if (!next || !s) return;
    [s beginConfiguration];
    if (self.rgVideoInput) [s removeInput:self.rgVideoInput];
    if ([s canAddInput:next]) { [s addInput:next]; self.rgVideoInput = next; }
    else if (self.rgVideoInput) [s addInput:self.rgVideoInput];
    [self setUpConnection];
    [s commitConfiguration];
}

- (void)tick {
    // (The circle behind the button swells with the voice: 1.12.0.)
    CGFloat level = MAX(0, MIN(1, ([self power] + 50) / 45));
    if (!self.video && self.rgStarted && !self.rgEnded) [self.rgLevels addObject:@(level)];
    self.rgLevel = level > self.rgLevel ? self.rgLevel * 0.4f + level * 0.6f : self.rgLevel * 0.8f + level * 0.2f;
    if (self.rgPulse && !self.rgEnded) {
        CGFloat k = 1 + self.rgLevel * 0.65f;
        [UIView animateWithDuration:0.05 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ self.rgPulse.transform = CGAffineTransformMakeScale(k, k); } completion:nil];
    }
    NSTimeInterval t = [self elapsed];
    int s = (int)t;
    self.rgTime.text = [NSString stringWithFormat:@"%d:%02d,%d", s / 60, s % 60, (int)((t - s) * 10)];
    if (self.rgRing) self.rgRing.strokeEnd = MIN(1, t / kNoteMax);
    if (t - self.rgLastTick >= 1 || !self.rgLastTick) {
        self.rgLastTick = MAX(t, 0.01);
        if (self.onTick) self.onTick();
    }
    if (t >= (self.video ? kNoteMax : kVoiceMax) - 0.05) [self finish];
}

- (void)fingerMoved:(CGPoint)offset {
    if (self.rgLocked || self.rgEnded) return;
    if (offset.x < -kCancelAt) { [self cancel]; return; }
    if (offset.y < -kLockAt) { [self lock]; return; }
    CGFloat dx = MIN(0, offset.x);
    self.rgSlide.transform = CGAffineTransformMakeTranslation(dx, 0);
    self.rgSlide.alpha = 1 - MIN(0.8f, -dx / kCancelAt);
    CGFloat dy = MIN(0, offset.y);
    self.rgLock.transform = CGAffineTransformMakeTranslation(0, dy / 2);
}

- (void)fingerLifted {
    if (self.rgLocked || self.rgEnded) return;
    [self finish];
}

- (void)lock {
    self.rgLocked = YES;
    self.rgSlide.hidden = YES;
    self.rgCancelButton.hidden = NO;
    [UIView animateWithDuration:0.2 animations:^{ self.rgLock.alpha = 0; }];
    // The big button now sends.
    [self.rgBig setImage:[RGFormat icon:@"send" side:26 color:[UIColor whiteColor]] forState:UIControlStateNormal];
    self.rgBig.userInteractionEnabled = YES;
}

- (void)cancel {
    if (self.rgEnded) return;
    self.rgCancelled = YES;
    [self stop];
}

- (void)finish {
    if (self.rgEnded) return;
    if ([self elapsed] < kShortest) self.rgCancelled = YES;
    [self stop];
}

- (void)failed:(NSString *)why {
    [[[UIAlertView alloc] initWithTitle:nil message:why delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
    self.rgCancelled = YES;
    [self stop];
}

- (void)stop {
    if (!self.rgEnded) self.rgStopAt = [self elapsed];
    self.rgEnded = YES;
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    if (self.video) {
        if (self.rgMovie.isRecording) [self.rgMovie stopRecording];   // (then the delegate)
        else if (!self.rgSwitching) [self endedWithFile:self.rgSegments.count > 0];
        // (switching: the delegate's restart sees it ended)
    } else {
        NSTimeInterval t = self.rgAudio.currentTime;
        [self.rgAudio stop];
        self.rgAudio = nil;
        [self deliver:!self.rgCancelled duration:t preview:nil];
    }
}

- (void)captureOutput:(AVCaptureFileOutput *)output didFinishRecordingToOutputFileAtURL:(NSURL *)url
      fromConnections:(NSArray *)connections error:(NSError *)error {
    BOOL ok = !error || [error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] boolValue];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (ok) [self.rgSegments addObject:url.path];
        if (self.rgSwitching && !self.rgEnded) {
            // The other camera, then the next piece (for what's left of the minute).
            dispatch_async(self.rgQueue, ^{
                [self swapCamera];
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.rgSwitching = NO;
                    if (self.rgEnded) { [self endedWithFile:self.rgSegments.count > 0]; return; }
                    self.rgMovie.maxRecordedDuration = CMTimeMakeWithSeconds(MAX(0.5, kNoteMax - self.rgDoneTime), 600);
                    [self.rgMovie startRecordingToOutputFileURL:[self nextSegment] recordingDelegate:self];
                });
            });
            return;
        }
        self.rgSwitching = NO;
        if (!self.rgEnded) { self.rgStopAt = kNoteMax; self.rgEnded = YES; [self.rgTimer invalidate]; self.rgTimer = nil; }   // (the minute is up)
        [self endedWithFile:self.rgSegments.count > 0];
    });
}

- (void)endedWithFile:(BOOL)ok {
    AVCaptureSession *s = self.rgSession;
    [self hideUI];
    __block BOOL keep = ok && !self.rgCancelled;
    NSString *file = self.rgFile;
    NSArray *segments = [self.rgSegments copy];
    // The message shows at once (made ready meanwhile).
    if (keep && self.onStopped && MAX(self.rgStopAt, self.rgDoneTime) >= kShortest) self.onStopped(MAX(self.rgStopAt, self.rgDoneTime));
    self.onStopped = nil;
    void (^progress)(float) = self.onPreparing;
    // (Off the main thread: stopping the camera and reading the file
    // stalled the chat, 1.12.0's first build.)
    dispatch_async(self.rgQueue ?: dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // (The file first: stopping the camera takes seconds on the 4S, and
        // the message waited for it in "Preparing". It stops after.)
        NSTimeInterval t = 0;
        UIImage *preview = nil;
        if (keep) keep = [RGRecorder join:segments into:file progress:progress];
        for (NSString *one in segments) [[NSFileManager defaultManager] removeItemAtPath:one error:NULL];
        if (keep) {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil];
            t = CMTimeGetSeconds(asset.duration);
            AVAssetImageGenerator *gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
            gen.appliesPreferredTrackTransform = YES;
            gen.maximumSize = CGSizeMake(320, 320);
            CGImageRef frame = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(MIN(0.3, t / 2), 600) actualTime:NULL error:NULL];
            if (frame) {
                size_t w = CGImageGetWidth(frame), h = CGImageGetHeight(frame), side = MIN(w, h);
                CGImageRef square = CGImageCreateWithImageInRect(frame, CGRectMake((w - side) / 2, (h - side) / 2, side, side));
                preview = [UIImage imageWithCGImage:square];
                CGImageRelease(square);
                CGImageRelease(frame);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self deliver:keep && t >= kShortest duration:t preview:preview];
        });
        [s stopRunning];
        // (The audio session goes back to quiet once the camera has let go.)
        if (s) dispatch_async(dispatch_get_main_queue(), ^{ [[RGMedia shared] quietIfIdle]; });
    });
}

// The pieces as one movie (one piece: just moved). Blocks: off the main thread.
+ (BOOL)join:(NSArray *)segments into:(NSString *)file progress:(void (^)(float))progress {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:file error:NULL];
    if (segments.count == 1) return [fm moveItemAtPath:segments[0] toPath:file error:NULL];
    AVMutableComposition *comp = [AVMutableComposition composition];
    AVMutableCompositionTrack *vt = [comp addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    AVMutableCompositionTrack *at = [comp addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTime cursor = kCMTimeZero;
    BOOL first = YES, differ = NO;
    CGAffineTransform firstT = CGAffineTransformIdentity;
    CGSize natural = CGSizeZero;
    NSMutableArray *starts = [NSMutableArray array], *transforms = [NSMutableArray array];
    for (NSString *one in segments) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:one] options:nil];
        CMTimeRange range = CMTimeRangeMake(kCMTimeZero, asset.duration);
        AVAssetTrack *v = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
        AVAssetTrack *a = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
        if (!v) continue;
        if (first) { vt.preferredTransform = firstT = v.preferredTransform; natural = v.naturalSize; first = NO; }
        else if (!CGAffineTransformEqualToTransform(v.preferredTransform, firstT)) differ = YES;
        [starts addObject:[NSValue valueWithCMTime:cursor]];
        [transforms addObject:[NSValue valueWithCGAffineTransform:v.preferredTransform]];
        [vt insertTimeRange:range ofTrack:v atTime:cursor error:NULL];
        if (a) [at insertTimeRange:range ofTrack:a atTime:cursor error:NULL];
        cursor = CMTimeAdd(cursor, asset.duration);
    }
    if (first) return NO;
    // (1.12.0) Pieces from both cameras: the front one's mirroring is in
    // its track's transform, which one track can't hold for all of them
    // (the back camera came out mirrored). Each piece keeps its own, and
    // the picture is made again; one camera's pieces just pass through.
    AVMutableVideoComposition *video = nil;
    if (differ) {
        CGRect box = CGRectApplyAffineTransform(CGRectMake(0, 0, natural.width, natural.height), firstT);
        video = [AVMutableVideoComposition videoComposition];
        video.renderSize = CGSizeMake(fabs(box.size.width), fabs(box.size.height));
        video.frameDuration = CMTimeMake(1, 30);
        AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:vt];
        for (NSUInteger i = 0; i < starts.count; i++)
            [layer setTransform:[transforms[i] CGAffineTransformValue] atTime:[starts[i] CMTimeValue]];
        AVMutableVideoCompositionInstruction *all = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
        all.timeRange = CMTimeRangeMake(kCMTimeZero, cursor);
        all.layerInstructions = @[layer];
        video.instructions = @[all];
        vt.preferredTransform = CGAffineTransformIdentity;
    }
    AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:comp presetName:video ? AVAssetExportPreset640x480 : AVAssetExportPresetPassthrough];
    if (video) ex.videoComposition = video;
    ex.outputURL = [NSURL fileURLWithPath:file];
    ex.outputFileType = AVFileTypeQuickTimeMovie;
    dispatch_semaphore_t wait = dispatch_semaphore_create(0);
    [ex exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(wait); }];
    while (dispatch_semaphore_wait(wait, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)))) {
        float p = ex.progress;
        if (progress) dispatch_async(dispatch_get_main_queue(), ^{ progress(p); });
    }
    return ex.status == AVAssetExportSessionStatusCompleted;
}

- (NSArray *)waveform {
    NSUInteger n = self.rgLevels.count;
    if (!n) return @[];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:100];
    for (NSUInteger i = 0; i < 100; i++) {
        NSUInteger from = i * n / 100, to = MAX(from + 1, (i + 1) * n / 100);
        CGFloat peak = 0;
        for (NSUInteger j = from; j < to && j < n; j++) peak = MAX(peak, [self.rgLevels[j] floatValue]);
        [out addObject:@((int)lroundf(peak * 31))];
    }
    return out;
}

- (void)deliver:(BOOL)ok duration:(NSTimeInterval)t preview:(UIImage *)preview {
    if (!self.video) [self hideUI];
    [[RGMedia shared] quietIfIdle];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGRecordingEnded object:self];
    void (^done)(NSString *, NSTimeInterval, UIImage *) = self.rgDone;
    self.rgDone = nil;
    if (!ok) [[NSFileManager defaultManager] removeItemAtPath:self.rgFile error:NULL];
    if (done) done(ok ? self.rgFile : nil, t, preview);
}

#pragma mark - What shows

- (void)showUI {
    UIView *host = self.rgHost;
    CGRect bar = self.rgBar;
    if (self.video) {
        UIView *dim = [[UIView alloc] initWithFrame:CGRectMake(0, 0, host.bounds.size.width, bar.origin.y)];
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55f];
        dim.alpha = 0;
        [host addSubview:dim];
        self.rgDim = dim;
        // Pinching over it zooms (another hand's fingers, or once locked).
        dim.multipleTouchEnabled = YES;
        [dim addGestureRecognizer:[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)]];
        CGFloat y = MAX(10, bar.origin.y - kCircle - 64);
        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(roundf((host.bounds.size.width - kCircle) / 2), y, kCircle, kCircle)];
        box.backgroundColor = [UIColor blackColor];
        box.layer.cornerRadius = kCircle / 2;
        [dim addSubview:box];
        self.rgCircleBox = box;
        // The minute, as a ring around it.
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.frame = CGRectInset(box.bounds, -5, -5);
        ring.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kCircle / 2 + 5, kCircle / 2 + 5) radius:kCircle / 2 + 3
                                               startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES].CGPath;
        ring.fillColor = [UIColor clearColor].CGColor;
        ring.strokeColor = [UIColor whiteColor].CGColor;
        ring.lineWidth = 3;
        ring.strokeEnd = 0;
        [box.layer addSublayer:ring];
        self.rgRing = ring;
        // Front / back camera, under the circle (a tap with another finger,
        // or once locked).
        UIButton *flip = [UIButton buttonWithType:UIButtonTypeCustom];
        flip.frame = CGRectMake(roundf((host.bounds.size.width - 44) / 2), CGRectGetMaxY(box.frame) + 8, 44, 44);
        flip.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35f];
        flip.layer.cornerRadius = 22;
        flip.layer.borderWidth = 1;
        flip.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3f].CGColor;
        [flip setImage:[RGRecorder flipImage] forState:UIControlStateNormal];
        [flip addTarget:self action:@selector(flip) forControlEvents:UIControlEventTouchUpInside];
        [dim addSubview:flip];
        self.rgFlip = flip;
    }
    UIView *strip = [[UIView alloc] initWithFrame:bar];
    strip.backgroundColor = RGColor(0xf4f5f7, 0x1a2129);
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, bar.size.width, 1)];
    line.backgroundColor = RGColor(0xc8ccd1, 0x0b0f14);
    [strip addSubview:line];
    CGFloat mid = bar.size.height - 22;   // (the bar's last line: where the box was)
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(14, mid - 5, 10, 10)];
    dot.backgroundColor = [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1];
    dot.layer.cornerRadius = 5;
    CABasicAnimation *blink = [CABasicAnimation animationWithKeyPath:@"opacity"];
    blink.fromValue = @1; blink.toValue = @0.15;
    blink.duration = 0.6; blink.autoreverses = YES; blink.repeatCount = HUGE_VALF;
    [dot.layer addAnimation:blink forKey:@"blink"];
    [strip addSubview:dot];
    self.rgDot = dot;
    UILabel *time = [[UILabel alloc] initWithFrame:CGRectMake(30, mid - 10, 70, 20)];
    time.backgroundColor = [UIColor clearColor];
    time.font = [UIFont systemFontOfSize:16];
    time.textColor = RGColor(0x222222, 0xe8eaed);
    time.text = @"0:00,0";
    [strip addSubview:time];
    self.rgTime = time;
    UILabel *slide = [[UILabel alloc] initWithFrame:CGRectMake(100, mid - 10, bar.size.width - 100 - 70, 20)];
    slide.backgroundColor = [UIColor clearColor];
    slide.font = [UIFont systemFontOfSize:15];
    slide.textColor = RGColor(0x8a96a3, 0x8b96a2);
    slide.textAlignment = NSTextAlignmentCenter;
    slide.text = RGL(@"‹ Slide to cancel");
    [strip addSubview:slide];
    self.rgSlide = slide;
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeCustom];
    cancel.frame = slide.frame;
    cancel.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [cancel setTitle:RGL(@"Cancel") forState:UIControlStateNormal];
    [cancel setTitleColor:RGColor(0x2a74c4, 0x8fc1f2) forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    cancel.hidden = YES;
    [strip addSubview:cancel];
    self.rgCancelButton = cancel;
    [host addSubview:strip];
    self.rgStrip = strip;
    // The big round button over the send button (the finger's on it), and
    // the lock above it.
    CGPoint c = CGPointMake(CGRectGetMaxX(bar) - 6 - 17, CGRectGetMaxY(bar) - 5 - 17);
    UIView *lock = [[UIView alloc] initWithFrame:CGRectMake(c.x - 18, c.y - 40 - 70, 36, 62)];
    lock.backgroundColor = RGColor(0xffffff, 0x232c36);
    lock.layer.cornerRadius = 18;
    lock.layer.borderWidth = 1;
    lock.layer.borderColor = RGColor(0xc8ccd1, 0x0b0f14).CGColor;
    UIImageView *lockIcon = [[UIImageView alloc] initWithImage:[RGRecorder lockImage]];
    lockIcon.frame = CGRectMake(6, 6, 24, 50);
    [lock addSubview:lockIcon];
    [host addSubview:lock];
    self.rgLock = lock;
    UIButton *big = [UIButton buttonWithType:UIButtonTypeCustom];
    big.frame = CGRectMake(c.x - 36, c.y - 36, 72, 72);
    big.backgroundColor = [UIColor colorWithRed:0.25 green:0.53 blue:0.85 alpha:1];
    big.layer.cornerRadius = 36;
    [big setImage:[RGFormat icon:self.video ? @"camcorder" : @"mic" side:28 color:[UIColor whiteColor]] forState:UIControlStateNormal];
    big.userInteractionEnabled = NO;   // (the finger's on the send button; locked, it sends)
    [big addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];
    // Its loudness circle, behind it.
    UIView *pulse = [[UIView alloc] initWithFrame:big.frame];
    pulse.backgroundColor = [UIColor colorWithRed:0.25 green:0.53 blue:0.85 alpha:0.22f];
    pulse.layer.cornerRadius = 36;
    pulse.userInteractionEnabled = NO;
    [host addSubview:pulse];
    self.rgPulse = pulse;
    [host addSubview:big];
    self.rgBig = big;
    big.transform = CGAffineTransformMakeScale(0.5, 0.5);
    [UIView animateWithDuration:0.2 animations:^{
        big.transform = CGAffineTransformIdentity;
        self.rgDim.alpha = 1;
    }];
}

- (void)hideUI {
    [self.rgDot.layer removeAllAnimations];
    if (self.rgHidden) return;
    self.rgHidden = YES;
    NSArray *views = @[self.rgStrip ?: [NSNull null], self.rgBig ?: [NSNull null], self.rgLock ?: [NSNull null], self.rgDim ?: [NSNull null],
        self.rgPulse ?: [NSNull null]];
    [UIView animateWithDuration:0.2 animations:^{
        for (id v in views) if (v != [NSNull null]) [v setAlpha:0];
    } completion:^(BOOL finished) {
        for (id v in views) if (v != [NSNull null]) [v removeFromSuperview];
    }];
}

// Two arrows going round (switch the camera), drawn the iOS 6 way: thick,
// big heads, lit from above, a dark shadow under them.
+ (UIImage *)flipImage {
    CGSize size = CGSizeMake(28, 28);
    // The arrows alone, white.
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor whiteColor] setStroke];
    [[UIColor whiteColor] setFill];
    CGContextSetLineWidth(c, 3);
    CGFloat cx = 14, cy = 14, r = 8;
    CGContextAddArc(c, cx, cy, r, M_PI * 1.0, M_PI * 1.72, 0);
    CGContextStrokePath(c);
    CGContextAddArc(c, cx, cy, r, M_PI * 0.0, M_PI * 0.72, 0);
    CGContextStrokePath(c);
    for (int k = 0; k < 2; k++) {
        CGFloat ang = M_PI * (k ? 0.72 : 1.72);
        CGPoint e = CGPointMake(cx + r * cosf(ang), cy + r * sinf(ang));
        CGPoint dir = CGPointMake(-sinf(ang), cosf(ang));   // (along the circle, onwards)
        CGPoint out = CGPointMake(cosf(ang), sinf(ang));
        CGContextMoveToPoint(c, e.x + dir.x * 5, e.y + dir.y * 5);
        CGContextAddLineToPoint(c, e.x + out.x * 4.5 - dir.x * 1, e.y + out.y * 4.5 - dir.y * 1);
        CGContextAddLineToPoint(c, e.x - out.x * 4.5 - dir.x * 1, e.y - out.y * 4.5 - dir.y * 1);
        CGContextClosePath(c);
        CGContextFillPath(c);
    }
    // Lit from above: white to a cool gray.
    CGContextSetBlendMode(c, kCGBlendModeSourceAtop);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat stops[] = { 1, 1, 1, 1,   0.74f, 0.78f, 0.84f, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, stops, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, 4), CGPointMake(0, 24), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    UIImage *glyph = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    // With its shadow.
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextSetShadowWithColor(UIGraphicsGetCurrentContext(), CGSizeMake(0, 1), 1, [UIColor colorWithWhite:0 alpha:0.7f].CGColor);
    [glyph drawAtPoint:CGPointZero];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// A padlock over an arrow up: slide up to lock.
+ (UIImage *)lockImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 50), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    UIColor *color = RGColor(0x8a96a3, 0x8b96a2);
    [color setStroke];
    [color setFill];
    CGContextSetLineWidth(c, 2);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    // The shackle and the body.
    CGContextAddArc(c, 12, 10, 4.5, M_PI, 0, 0);
    CGContextAddLineToPoint(c, 16.5, 13);
    CGContextMoveToPoint(c, 7.5, 10);
    CGContextAddLineToPoint(c, 7.5, 13);
    CGContextStrokePath(c);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 13, 14, 10) cornerRadius:2] fill];
    // The arrow.
    CGContextMoveToPoint(c, 12, 44); CGContextAddLineToPoint(c, 12, 31);
    CGContextMoveToPoint(c, 7.5, 35.5); CGContextAddLineToPoint(c, 12, 31); CGContextAddLineToPoint(c, 16.5, 35.5);
    CGContextStrokePath(c);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@end
