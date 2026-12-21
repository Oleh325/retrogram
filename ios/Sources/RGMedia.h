#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
@class AVPlayer;
@class AVPlayerLayer;

// Videos, GIFs, video and voice messages, music and files (app 0.8.1, the
// website's 0.8.0). A message's `media` is the API's { kind (video | gif |
// note | voice | audio | file), url (/media/<chat>/<msg>), ready, size,
// duration, name, title, ext }.
//
// Loading one has two steps: the server gets it from Telegram (and
// converts what iOS 6 can't play: /media/.../state, polled), then the
// phone downloads it into Library/Caches/media/ (kept 3 days). Progress
// covers both. GIFs come as silent MP4s (?as=video), which the app loops.
// Voice messages and music play here (one at a time); videos and files
// are opened by the chat screen once they're on the phone.

extern NSString * const RGMediaChanged;    // object: the media's key (progress, ready, failed, playing)
extern NSString * const RGMediaFinished;
extern NSString * const RGMediaStarted;    // (1.16.1) object: the key that started playing (the chat fetches its next one)   // object: the key of audio that played to its end
// Something starts playing with sound (object: who): others go quiet.
extern NSString * const RGMediaSoundStarted;

@interface RGMedia : NSObject
// Audio that mixes with other apps' (1.6.3), for silent players; `activate`
// takes the sound for ours, `quietIfIdle` gives it back.
+ (void)quietSession;
- (void)activate;
- (void)quietIfIdle;

+ (RGMedia *)shared;
+ (NSString *)keyOf:(NSDictionary *)media;

// A file already on the phone (1.1.18: a video just sent from here): it's
// copied in as this media's file.
- (void)useLocal:(NSString *)file for:(NSDictionary *)media;

// Clear cache (1.1.18): stops playing and deletes the files on the phone.
- (void)clearFiles;
- (void)accountChanged;   // (1.10.0)
// The Clear Cache page (1.1.18): bytes per kind on the phone ("note":
// video messages, "gif", "other"), read on any thread, and deleting kinds.
+ (NSDictionary *)usage;
+ (NSString *)folder;      // (1.14.0: for the cache limits)
- (void)clearKinds:(NSSet *)kinds;

// The file on the phone, or nil.
- (NSString *)fileFor:(NSDictionary *)media;
- (BOOL)isLoading:(NSDictionary *)media;
// 0-1 while loading.
- (float)progressOf:(NSDictionary *)media;
// byHand: a failure is shown (else quiet, for auto-download).
- (void)load:(NSDictionary *)media byHand:(BOOL)byHand;
- (void)cancel:(NSDictionary *)media;
// The screen on screen (1.4.4: a chat's key, or "list"): downloads started
// by hand always go, automatic ones of other screens are stopped (they
// start again when shown), and at most 2 automatic ones download at once,
// this screen's first.
- (void)setFocus:(NSString *)focus;

// Voice, music and (0.8.2) video messages with sound: one at a time, here
// (so they go on off screen). Plays it (loading it first), or pauses /
// resumes it.
- (void)toggle:(NSDictionary *)media;
- (void)play:(NSDictionary *)media;
- (void)stopAudio;
- (void)pauseForRecording;   // 1.18.3: paused, kept on the strip
// 1.10.8: voice and video messages at 1x / 1.5x / 2x (kept for good,
// RGPlaybackSpeed); music always at 1x. nextSpeed steps to the next one
// and applies it to what plays now.
+ (float)speed;
- (void)nextSpeed;
+ (BOOL)speedApplies:(NSDictionary *)media;
+ (NSString *)speedLabel;                  // "1x", "1.5x", "2x"
- (BOOL)isUnheard:(NSDictionary *)media;   // (1.10.2) nobody played it yet (ours: them; theirs: us)
- (BOOL)isPlaying:(NSDictionary *)media;   // playing now (not paused)
- (BOOL)isCurrent:(NSDictionary *)media;   // playing or paused
// The one playing or paused (1.8.0: the Now playing strip), or nil.
@property (nonatomic, readonly) NSDictionary *currentMedia;
// 1.8.0: what plays after it once the chat it came from isn't on screen
// (that chat goes on with its voice and video messages: set when it's left).
@property (nonatomic, strong) NSArray *upNext;
// 1.16.0, music as a playlist: the chat's music (every song Telegram
// finds there, oldest first) once one starts; next / previous step
// through it (voice and video messages: the next one in the chat, or the
// start of this one). Also the lock screen's and the headphones' buttons.
@property (nonatomic, strong, readonly) NSArray *playlist;
- (NSInteger)playlistIndex;                // of the current one, or NSNotFound
- (BOOL)hasNext;
- (BOOL)hasPrevious;
- (void)playNext;
- (void)playPrevious;
- (void)remoteEvent:(UIEvent *)event;      // (the app delegate's remoteControlReceivedWithEvent:)
- (NSTimeInterval)audioTime;               // of the current one
- (NSTimeInterval)audioDuration;
- (float)audioProgress;                    // 0-1
- (void)seekTo:(float)fraction;            // the current one
// The player of a video message playing with sound, for its circle.
- (AVPlayer *)videoPlayerFor:(NSDictionary *)media;
// (1.8.0) The one layer showing the playing video message: hooking a player
// to a layer blocks the 4S for ~200 ms, so it's done once per video message
// and the tiles / the floating circle only move this layer between them.
@property (nonatomic, strong, readonly) AVPlayerLayer *videoLayer;

// Does auto-download (Settings) take this one? Like the website's limits:
// videos, GIFs and video messages up to 10 MB, the rest up to 1 MB.
+ (BOOL)autoLoads:(NSDictionary *)media;
// Starts it quietly if auto-download takes it and it wasn't stopped by
// hand (the ✕: only a tap starts that one again).
- (void)autoLoad:(NSDictionary *)media;

@end
