#import <UIKit/UIKit.h>

// 1.12.0: recording a voice message (the microphone, AAC) or a video
// message (the front camera, a circle on screen), like Telegram: the
// finger holds the send bar's mic, slides left to cancel or up to lock
// (then Send / Cancel on the strip). It lays its own strip over the send
// bar and, for video, the circle above it.
// Posted as recording starts / ends: the chat's silent loops pause
// meanwhile (they held up the microphone and the camera, 1.12.0).
extern NSString * const RGRecordingStarted, * const RGRecordingEnded;

@interface RGRecorder : NSObject
// file: the recording (tmp); preview: a video's middle square (nil for
// voice). Called once with nil when cancelled or too short.
- (id)initVideo:(BOOL)video host:(UIView *)host bar:(CGRect)bar
           done:(void (^)(NSString *file, NSTimeInterval duration, UIImage *preview))done;
@property (nonatomic, copy) void (^onTick)(void);   // about every second while recording
// (1.12.0) A video message about to be kept: called as soon as recording
// stops (the file comes in `done` seconds later), then with how far
// joining the pieces got (0-1).
@property (nonatomic, copy) void (^onStopped)(NSTimeInterval duration);
@property (nonatomic, copy) void (^onPreparing)(float progress);
@property (nonatomic, readonly) BOOL video;
// A voice message's loudness over its length: 100 values 0-31, like
// Telegram's waveform (1.12.0).
@property (nonatomic, readonly) NSArray *waveform;
// (1.12.1) A video message's zoom over time, for the server to apply
// ("<seconds>:<factor>,..."), or nil when it wasn't zoomed (or the camera
// zoomed itself).
@property (nonatomic, readonly) NSString *zoomSteps;
- (void)start;
// The finger's move from where it went down (left: cancel, up: lock).
- (void)fingerMoved:(CGPoint)offset;
// The finger lifted: sends, unless locked (then the strip's buttons do).
- (void)fingerLifted;
- (void)cancel;
@end
