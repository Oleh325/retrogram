#import "RGFiles.h"
#import "RGPerf.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import "RGChatViewController+Private.h"
#import "RGJSON.h"

// attaching photos, videos and files (0.9.8).
@implementation RGChatViewController (Attach)

#pragma mark - attaching photos and videos (0.9.8, the website's 0.9.0)

// The website's clock icon: a circle with two hands, 13 pt.
- (UIImage *)clockImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(13, 13), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 11, 11)];
    [p moveToPoint:CGPointMake(6.5, 3.5)];
    [p addLineToPoint:CGPointMake(6.5, 6.5)];
    [p addLineToPoint:CGPointMake(8.8, 7.8)];
    p.lineWidth = 1.4;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The website's paperclip (icons.js: three half circles joined by lines).
- (UIImage *)clipImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 22.0f / 24, 22.0f / 24);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(16.5, 7.5)];
    [p addLineToPoint:CGPointMake(8.7, 15.3)];
    [p addArcWithCenter:CGPointMake(10.1, 16.7) radius:1.98 startAngle:-3 * M_PI_4 endAngle:M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(19.6, 10)];
    [p addArcWithCenter:CGPointMake(16.75, 7.15) radius:4.03 startAngle:M_PI_4 endAngle:-3 * M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(5.6, 12.6)];
    [p addArcWithCenter:CGPointMake(9.85, 16.85) radius:6.01 startAngle:-3 * M_PI_4 endAngle:M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(20.5, 14.7)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (BOOL)canAttach {
    if ([self.rgMode isEqualToString:@"edit"] && self.rgSwapTarget) return YES;   // (1.13.1: a replacement)
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) {
        [self tell:self.rgEditMedia ? RGL(@"To change a photo or video, tap the strip above the box.") : RGL(@"Photos can't be added while editing or forwarding.")];
        return NO;
    }
    if (self.rgAttachments.count >= kMaxAttachments) { [self tell:RGL(@"Up to 10 photos and videos at a time.")]; return NO; }
    return YES;
}

// The paperclip (1.1.17): the camera or the library (iOS's own words).
- (void)attachTapped {
    if (![self canAttach]) return;
    BOOL camera = [UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    // (1.18.1: photos and videos only where some kind of them may go;
    // files go as files.)
    BOOL media = [self may:@"photos"] || [self may:@"videos"] || [self may:@"files"];
    if (camera && media) [sheet addButtonWithTitle:RGL(@"Take Photo or Video")];
    if (media) [sheet addButtonWithTitle:RGL(@"Choose Photo or Video")];   // (1.11.0: was Choose Existing)
    // (1.21.0) Songs from the iPod library, files from the app's folder.
    if (!self.rgSwapTarget && [self may:@"music"]) [sheet addButtonWithTitle:RGL(@"Music")];
    if (!self.rgSwapTarget && [self may:@"files"]) [sheet addButtonWithTitle:RGL(@"File")];
    if (self.rgPolls && !self.rgSwapTarget && [self may:@"polls"]) [sheet addButtonWithTitle:RGL(@"Poll")];   // (1.9.0)
    if (!self.rgSwapTarget && ![self.rgMode isEqualToString:@"edit"]) [sheet addButtonWithTitle:RGL(@"Location")];   // (1.15.0)
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachSheet;
    [self.rgInput resignFirstResponder];
    [self closeStickers:YES];
    [sheet showInView:self.view];
}

// Several from the library at once.
- (void)chooseExisting {
    if (![self canAttach]) return;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    __weak RGChatViewController *weakSelf = self;
    NSUInteger max = self.rgSwapTarget ? 1 : kMaxAttachments - self.rgAttachments.count;
    UINavigationController *picker = [RGAssetPicker pickerWithMax:max done:^(NSArray *assets) {
        RGChatViewController *me = weakSelf;
        for (ALAsset *a in assets) [me addAsset:a];
    }];
    [self presentViewController:picker animated:YES completion:nil];
}

// 1.21.0: songs, each exported from the iPod library into the outbox's
// folder and sent as music (one message each, or a group).
- (void)chooseMusic {
    if (![self canAttach]) return;
    for (NSDictionary *a in self.rgAttachments)
        if (![a[@"kind"] isEqual:@"audio"]) { [self tell:RGL(@"Send music separately from other files.")]; return; }
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    __weak RGChatViewController *weakSelf = self;
    [RGMusicPicker pickFrom:self max:kMaxAttachments - self.rgAttachments.count done:^(NSArray *items) {
        for (id item in items) [weakSelf addSong:item];
    }];
}

// (NSData's base64 methods came with iOS 7.)
static NSString *base64Of(NSData *data) {
    static const char abc[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const unsigned char *b = data.bytes;
    NSUInteger n = data.length;
    NSMutableData *out = [NSMutableData dataWithLength:(n + 2) / 3 * 4];
    char *o = out.mutableBytes;
    for (NSUInteger i = 0; i < n; i += 3) {
        unsigned v = b[i] << 16 | (i + 1 < n ? b[i + 1] << 8 : 0) | (i + 2 < n ? b[i + 2] : 0);
        *o++ = abc[v >> 18 & 63];
        *o++ = abc[v >> 12 & 63];
        *o++ = i + 1 < n ? abc[v >> 6 & 63] : '=';
        *o++ = i + 2 < n ? abc[v & 63] : '=';
    }
    return [[NSString alloc] initWithData:out encoding:NSASCIIStringEncoding];
}

- (void)addSong:(id)item {
    MPMediaItem *song = item;
    if (self.rgAttachments.count >= kMaxAttachments) return;
    NSString *title = [song valueForProperty:MPMediaItemPropertyTitle] ?: @"";
    NSString *artist = [song valueForProperty:MPMediaItemPropertyArtist] ?: @"";
    double duration = [[song valueForProperty:MPMediaItemPropertyPlaybackDuration] doubleValue];
    MPMediaItemArtwork *art = [song valueForProperty:MPMediaItemPropertyArtwork];
    UIImage *cover = [art imageWithSize:CGSizeMake(112, 112)];
    NSString *name = artist.length && title.length ? [NSString stringWithFormat:@"%@ - %@", artist, title] : title.length ? title : RGL(@"Music");
    name = [[[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:"]] componentsJoinedByString:@" "] stringByAppendingString:@".m4a"];
    NSMutableDictionary *a = [@{ @"kind": @"audio", @"state": @"preparing", @"title": title, @"artist": artist,
        @"duration": @((long)duration), @"fileName": name,
        @"thumb": cover ? [RGChatViewController square:cover side:112] : [RGFiles musicTile:112] } mutableCopy];
    // (The cover goes along as a field: the export leaves it out of the file.)
    // (imageWithSize: gives the artwork at its own size, often 600 px and
    // more: drawn at 320 at most here, so the field stays small.)
    UIImage *big = [art imageWithSize:CGSizeMake(320, 320)];
    if (big.size.width > 0 && big.size.height > 0) {
        CGFloat k = MIN(1, 320 / MAX(big.size.width * big.scale, big.size.height * big.scale));
        CGSize size = CGSizeMake(round(big.size.width * big.scale * k), round(big.size.height * big.scale * k));
        UIGraphicsBeginImageContextWithOptions(size, YES, 1);
        [big drawInRect:CGRectMake(0, 0, size.width, size.height)];
        big = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    NSData *jpeg = big ? UIImageJPEGRepresentation(big, 0.8) : nil;
    if (jpeg.length && jpeg.length < 90000) a[@"cover"] = base64Of(jpeg);
    [self.rgAttachments addObject:a];
    [self showAttachments];
    NSString *file = [[RGOutbox folder] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%.0f-%u.m4a", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random()]];
    [RGMusicPicker export:song to:file done:^(NSString *error) {
        if ([a[@"dropped"] boolValue] || [self.rgAttachments indexOfObjectIdenticalTo:a] == NSNotFound) {
            [[NSFileManager defaultManager] removeItemAtPath:file error:NULL];
            return;
        }
        if (error) {
            a[@"state"] = @"error";
            a[@"hard"] = @YES;
            a[@"error"] = error;
            [self showAttachments];
            [self tell:error];
            return;
        }
        a[@"file"] = file;
        a[@"state"] = @"uploading";
        [self showAttachments];
        [[RGOutbox shared] upload:a chat:self.rgChatId];
    }];
}

// Files from the app's folder (and the phone's, where allowed).
- (void)chooseFiles {
    if (![self canAttach]) return;
    // (1.21.2: songs may be added to songs; addFiles: refuses a mix)
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    __weak RGChatViewController *weakSelf = self;
    UINavigationController *browser = [RGFileBrowser browserWithMax:kMaxAttachments - self.rgAttachments.count done:^(NSArray *paths) {
        [weakSelf addFiles:paths moving:NO];
    }];
    [self presentViewController:browser animated:YES completion:nil];
}

// Each file copied (or, handed over by another app, moved) into the
// outbox's folder and sent as a file under its own name; photos and
// videos already attached become files too (an album is all files or none).
- (void)addFiles:(NSArray *)paths moving:(BOOL)move {
    // (1.21.2) Songs (MP3 / M4A / AAC) picked on their own go as music,
    // with their tags and cover, like the Music picker's: as files,
    // Telegram showed them as plain file rows.
    BOOL songs = paths.count > 0, others = NO;
    for (NSString *p in paths) if (![@[@"mp3", @"m4a", @"aac"] containsObject:p.pathExtension.lowercaseString]) songs = NO;
    for (NSDictionary *a in self.rgAttachments) if (![a[@"kind"] isEqual:@"audio"]) others = YES;
    if (songs && !others && [self may:@"music"]) {
        for (NSString *p in paths) [self addSongFile:p moving:move];
        return;
    }
    BOOL music = NO;
    for (NSDictionary *a in self.rgAttachments) if ([a[@"kind"] isEqual:@"audio"]) music = YES;
    if (music) { [self tell:RGL(@"Send music separately from other files.")]; return; }
    if (!self.rgAsFiles && self.rgAttachments.count) [self setAsFiles:YES];
    self.rgAsFiles = YES;
    for (NSString *path in paths) {
        if (self.rgAttachments.count >= kMaxAttachments) break;
        NSString *name = path.lastPathComponent;
        NSMutableDictionary *a = [@{ @"kind": @"file", @"state": @"preparing", @"asFile": @YES, @"fixed": @YES, @"fileName": name,
            @"thumb": [RGFiles fileTile:name.pathExtension side:112] } mutableCopy];
        [self.rgAttachments addObject:a];
        dispatch_async([RGChatViewController prepQueue], ^{
            NSFileManager *fm = [[NSFileManager alloc] init];
            NSString *ext = name.pathExtension.length ? name.pathExtension : @"bin";
            NSString *file = [[RGOutbox folder] stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%.0f-%u.%@", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), ext]];
            BOOL ok = move ? [fm moveItemAtPath:path toPath:file error:NULL] : NO;
            if (!ok) ok = [fm linkItemAtPath:path toPath:file error:NULL] || [fm copyItemAtPath:path toPath:file error:NULL];
            UIImage *thumb = ok ? [RGFiles thumbOfImageFile:file side:112] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.rgAttachments indexOfObjectIdenticalTo:a] == NSNotFound) { if (ok) [fm removeItemAtPath:file error:NULL]; return; }
                if (!ok) {
                    a[@"state"] = @"error";
                    a[@"hard"] = @YES;
                    a[@"error"] = RGL(@"This file couldn't be read.");
                    [self showAttachments];
                    return;
                }
                if (thumb) a[@"thumb"] = thumb;
                a[@"file"] = file;
                a[@"state"] = @"uploading";
                [self showAttachments];
                [[RGOutbox shared] upload:a chat:self.rgChatId];
            });
        });
    }
    [self showAttachments];
}

// (1.21.2) A song file (from the browser, or another app): its title,
// artist, length and cover read by AVFoundation; the server reads them
// again from the file when they're missing.
- (void)addSongFile:(NSString *)path moving:(BOOL)move {
    if (self.rgAttachments.count >= kMaxAttachments) return;
    NSString *name = path.lastPathComponent;
    NSMutableDictionary *a = [@{ @"kind": @"audio", @"state": @"preparing", @"title": @"", @"artist": @"", @"duration": @0,
        @"fileName": name, @"thumb": [RGFiles musicTile:112] } mutableCopy];
    [self.rgAttachments addObject:a];
    [self showAttachments];
    dispatch_async([RGChatViewController prepQueue], ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        NSString *file = [[RGOutbox folder] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%.0f-%u.%@", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), name.pathExtension.lowercaseString]];
        BOOL ok = move ? [fm moveItemAtPath:path toPath:file error:NULL] : NO;
        if (!ok) ok = [fm linkItemAtPath:path toPath:file error:NULL] || [fm copyItemAtPath:path toPath:file error:NULL];
        NSString *title = @"", *artist = @"";
        UIImage *art = nil;
        double duration = 0;
        if (ok) {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil];
            duration = CMTimeGetSeconds(asset.duration);
            for (AVMetadataItem *item in asset.commonMetadata) {
                if ([item.commonKey isEqualToString:AVMetadataCommonKeyTitle] && [item.stringValue length]) title = item.stringValue;
                else if ([item.commonKey isEqualToString:AVMetadataCommonKeyArtist] && [item.stringValue length]) artist = item.stringValue;
                else if ([item.commonKey isEqualToString:AVMetadataCommonKeyArtwork]) {
                    // (iOS 6: NSData, or for ID3 a dictionary with its "data")
                    id v = item.value;
                    NSData *d = [v isKindOfClass:[NSData class]] ? v : [v isKindOfClass:[NSDictionary class]] ? v[@"data"] : nil;
                    if ([d isKindOfClass:[NSData class]]) art = [UIImage imageWithData:d];
                }
            }
        }
        UIImage *thumb = art ? [RGChatViewController square:art side:112] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.rgAttachments indexOfObjectIdenticalTo:a] == NSNotFound) { if (ok) [fm removeItemAtPath:file error:NULL]; return; }
            if (!ok) {
                a[@"state"] = @"error";
                a[@"hard"] = @YES;
                a[@"error"] = RGL(@"This file couldn't be read.");
                [self showAttachments];
                return;
            }
            a[@"title"] = title;
            a[@"artist"] = artist;
            if (duration > 0 && !isnan(duration)) a[@"duration"] = @((long)duration);
            if (thumb) a[@"thumb"] = thumb;
            a[@"file"] = file;
            a[@"state"] = @"uploading";
            [self showAttachments];
            [[RGOutbox shared] upload:a chat:self.rgChatId];
        });
    });
}

// The library item's own bytes, copied into the outbox's folder (a piece
// at a time: a video can be big).
- (void)addAssetAsFile:(ALAsset *)asset {
    if (self.rgAttachments.count >= kMaxAttachments) return;
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    [self copyAsset:asset into:[self newAttachment:video]];
}

- (void)copyAsset:(ALAsset *)asset into:(NSMutableDictionary *)a {
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    a[@"asset"] = asset;
    a[@"asFile"] = @YES;
    a[@"thumb"] = [RGChatViewController square:[UIImage imageWithCGImage:asset.thumbnail] side:112];
    long duration = video ? (long)[[asset valueForProperty:ALAssetPropertyDuration] doubleValue] : 0;
    [self showAttachments];
    dispatch_async([RGChatViewController prepQueue], ^{
        ALAssetRepresentation *rep = asset.defaultRepresentation;
        NSString *name = rep.filename.length ? rep.filename : (video ? @"video.mov" : @"photo.jpg");
        NSString *ext = name.pathExtension.length ? name.pathExtension : (video ? @"mov" : @"jpg");
        NSString *file = [[RGOutbox folder] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%.0f-%u.%@", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), ext]];
        BOOL ok = [[NSFileManager defaultManager] createFileAtPath:file contents:nil attributes:nil];
        NSFileHandle *out = ok ? [NSFileHandle fileHandleForWritingAtPath:file] : nil;
        long long size = rep.size, done = 0;
        NSMutableData *buffer = [NSMutableData dataWithLength:1 << 20];
        while (out && done < size) {
            @autoreleasepool {
                NSUInteger got = [rep getBytes:buffer.mutableBytes fromOffset:done length:buffer.length error:NULL];
                if (!got) { ok = NO; break; }
                [out writeData:[NSData dataWithBytesNoCopy:buffer.mutableBytes length:got freeWhenDone:NO]];
                done += got;
            }
        }
        [out closeFile];
        if (!out || !ok || done != size) { [[NSFileManager defaultManager] removeItemAtPath:file error:NULL]; file = nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (duration > 0) a[@"duration"] = @(duration);
            if (!file) {
                a[@"state"] = @"error";
                a[@"hard"] = @YES;
                a[@"error"] = RGL(@"This photo or video couldn't be read.");
                [self showAttachments];
                return;
            }
            a[@"file"] = file;
            a[@"fileName"] = name;
            a[@"state"] = @"uploading";
            [self showAttachments];
            [[RGOutbox shared] upload:a chat:self.rgChatId];
        });
    });
}

- (void)pickFrom:(UIImagePickerControllerSourceType)source {
    if (![UIImagePickerController isSourceTypeAvailable:source]) return;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = source;
    NSArray *kinds = [UIImagePickerController availableMediaTypesForSourceType:source];
    picker.mediaTypes = [kinds filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", @[@"public.image", @"public.movie"]]];
    // Videos come at 640 x 480 (the server compresses them for Telegram).
    picker.videoQuality = UIImagePickerControllerQualityType640x480;
    picker.delegate = self;
    [self.rgInput resignFirstResponder];
    [self presentViewController:picker animated:YES completion:nil];
}

// Picked ones are prepared one at a time (a full-size photo takes a lot of
// memory on the 4S), in the background.
+ (dispatch_queue_t)prepQueue {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("retrogram.attach", DISPATCH_QUEUE_SERIAL); });
    return q;
}

// An upright JPEG of at most 2048 px, and its little square.
+ (NSData *)jpegOf:(UIImage *)image thumb:(UIImage **)thumb {
    CGSize s = image.size;
    CGFloat scale = MIN(1, 2048 / MAX(s.width, s.height));
    CGSize to = CGSizeMake(roundf(s.width * scale), roundf(s.height * scale));
    UIGraphicsBeginImageContextWithOptions(to, YES, 1);
    [image drawInRect:CGRectMake(0, 0, to.width, to.height)];   // (draws it upright)
    UIImage *upright = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (thumb) *thumb = [RGChatViewController square:upright side:112];
    return UIImageJPEGRepresentation(upright, 0.85f);
}

- (NSMutableDictionary *)newAttachment:(BOOL)video {
    NSMutableDictionary *a = [@{ @"kind": video ? @"video" : @"photo", @"state": @"preparing" } mutableCopy];
    if (self.rgSwapTarget && [self.rgMode isEqualToString:@"edit"]) {
        // (1.13.1) In place of an edited message's photo / video (one each).
        for (NSDictionary *old in [self.rgAttachments copy])
            if ([old[@"replaces"] longLongValue] == self.rgSwapTarget) { [self.rgAttachments removeObject:old]; [[RGOutbox shared] drop:(NSMutableDictionary *)old]; }
        a[@"replaces"] = @(self.rgSwapTarget);
        self.rgSwapTarget = 0;
    }
    [self.rgAttachments addObject:a];
    [self showAttachments];
    return a;
}

// Prepared (on the prep queue). 1.3.0: the file goes into the outbox's
// folder, where the upload and the message shown while it waits read it,
// also after the app was closed; a video gets its first frame there too.
// Once sent, the message shows them instead of a download button
// (1.1.18). temp: a library video's export, moved there.
- (void)prepared:(NSMutableDictionary *)a data:(NSData *)data thumb:(UIImage *)thumb duration:(long)duration video:(BOOL)video temp:(NSString *)temp {
    NSFileManager *fm = [[NSFileManager alloc] init];
    NSString *file = nil, *preview = nil;
    CGSize size = CGSizeZero;
    if (data) {
        NSString *stem = [[RGOutbox folder] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%.0f-%u", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random()]];
        file = [stem stringByAppendingString:video ? @".mp4" : @".jpg"];
        if (!(temp ? [fm moveItemAtPath:temp toPath:file error:NULL] : [data writeToFile:file atomically:NO])) file = nil;
        if (file && video) {
            AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil]];
            gen.appliesPreferredTrackTransform = YES;
            gen.maximumSize = CGSizeMake(640, 640);
            CGImageRef frame = [gen copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
            if (frame) {
                size = CGSizeMake(CGImageGetWidth(frame), CGImageGetHeight(frame));
                preview = [stem stringByAppendingString:@"-preview.jpg"];
                if (![UIImageJPEGRepresentation([UIImage imageWithCGImage:frame], 0.8f) writeToFile:preview atomically:NO]) preview = nil;
                CGImageRelease(frame);
            }
        } else if (file) {
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:file], NULL);
            if (source) {
                NSDictionary *props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
                size = CGSizeMake([props[(__bridge id)kCGImagePropertyPixelWidth] floatValue], [props[(__bridge id)kCGImagePropertyPixelHeight] floatValue]);
                CFRelease(source);
            }
        }
    }
    if (temp && !file) [fm removeItemAtPath:temp error:NULL];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (thumb) a[@"thumb"] = thumb;
        if (duration > 0) a[@"duration"] = @(duration);
        if (!file) {
            a[@"state"] = @"error";
            a[@"hard"] = @YES;
            a[@"error"] = RGL(@"This photo or video couldn't be read.");
            [self showAttachments];
            [[RGOutbox shared] kick];   // (sent already: it says so)
            return;
        }
        a[@"file"] = file;
        a[@"local"] = file;
        if ([a[@"pendingFile"] boolValue]) {
            // (1.11.0: taken with the camera in the files mode.)
            [a removeObjectForKey:@"pendingFile"];
            a[@"asFile"] = @YES;
            a[@"fileName"] = video ? @"video.mp4" : @"photo.jpg";
        }
        if (preview) a[@"preview"] = preview;
        if (size.width > 0 && size.height > 0) { a[@"w"] = @(size.width); a[@"h"] = @(size.height); }
        a[@"state"] = @"uploading";
        [self showAttachments];
        [[RGOutbox shared] upload:a chat:self.rgChatId];
    });
}

+ (void)dropLocal:(NSDictionary *)a {
    for (NSString *k in @[@"local", @"preview"])
        if ([a[k] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:a[k] error:NULL];
}

// Our newest photos and videos that weren't there before sending get the
// files from the phone (in order: an album's items as picked). Done on
// every answer while it's sending and once it's sent (the links change);
// dropped when they're all sent, or after 10 minutes.
- (void)matchSent:(NSArray *)messages {
    RGPERF("chat.matchSent");
    if (!self.rgSentLocal.count) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    for (NSDictionary *p in [self.rgSentLocal copy]) {
        NSArray *locals = p[@"locals"];
        NSMutableArray *found = [NSMutableArray array];
        for (NSDictionary *m in messages) {
            if (![m[@"out"] boolValue] || m[@"uid"] || ![m[@"photo"] isKindOfClass:[NSDictionary class]] || [p[@"before"] containsObject:m[@"id"] ?: @0]) continue;
            [found addObject:m];
        }
        [found sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"id"] compare:y[@"id"]]; }];
        BOOL allSent = NO;
        if (found.count >= locals.count) {
            NSArray *mine = [found subarrayWithRange:NSMakeRange(found.count - locals.count, locals.count)];
            allSent = YES;
            for (NSUInteger i = 0; i < locals.count; i++) {
                NSDictionary *l = locals[i], *photo = mine[i][@"photo"];
                BOOL video = [l[@"kind"] isEqual:@"video"];
                if (video != [photo[@"video"] boolValue]) { allSent = NO; continue; }
                NSString *picture = video ? l[@"preview"] : l[@"local"];
                if ([picture isKindOfClass:[NSString class]]) {
                    if ([photo[@"src"] length]) [RGImages useLocal:picture forURL:photo[@"src"]];
                    if ([photo[@"full"] length]) [RGImages useLocal:picture forURL:photo[@"full"]];
                }
                if (video && [l[@"local"] isKindOfClass:[NSString class]] && [photo[@"media"] isKindOfClass:[NSDictionary class]])
                    [[RGMedia shared] useLocal:l[@"local"] for:photo[@"media"]];
                NSString *src = RGStr(photo[@"src"]);
                NSRange u = [src rangeOfString:@"?u="];
                if (![mine[i][@"state"] isEqual:@"sent"] || u.location == NSNotFound || NSMaxRange(u) >= src.length) allSent = NO;
            }
        }
        if (allSent || now > [p[@"until"] doubleValue]) {
            // (What's needed was copied in; the temporary files go.)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                for (NSDictionary *l in locals) [RGChatViewController dropLocal:l];
            });
            [self.rgSentLocal removeObject:p];
        }
    }
}

// A video's first frame, as the row's square.
+ (UIImage *)frameOf:(AVAsset *)asset {
    AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
    gen.appliesPreferredTrackTransform = YES;
    gen.maximumSize = CGSizeMake(240, 240);
    CGImageRef frame = [gen copyCGImageAtTime:CMTimeMake(0, 1) actualTime:NULL error:NULL];
    if (!frame) return nil;
    UIImage *thumb = [RGChatViewController square:[UIImage imageWithCGImage:frame] side:112];
    CGImageRelease(frame);
    return thumb;
}

// One from the library picker: a photo at full size made upright, or a
// video made into a 640 x 480 MP4 (like the camera's) in a temporary file.
- (void)addAsset:(ALAsset *)asset {
    if (self.rgAttachments.count >= kMaxAttachments) return;
    // (1.11.0: in the files mode, picks go as files.)
    if (self.rgAsFiles) { [self addAssetAsFile:asset]; return; }
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    [self prepareAsset:asset into:[self newAttachment:video]];
}

- (void)prepareAsset:(ALAsset *)asset into:(NSMutableDictionary *)a {
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    a[@"asset"] = asset;   // (1.11.0: to go as a file instead, from the original)
    a[@"thumb"] = [RGChatViewController square:[UIImage imageWithCGImage:asset.thumbnail] side:112];
    [self showAttachments];
    dispatch_async([RGChatViewController prepQueue], ^{
        ALAssetRepresentation *rep = asset.defaultRepresentation;
        if (!video) {
            @autoreleasepool {
                CGImageRef full = rep.fullResolutionImage;
                UIImage *image = full ? [UIImage imageWithCGImage:full scale:1 orientation:(UIImageOrientation)rep.orientation] : nil;
                NSData *data = image ? [RGChatViewController jpegOf:image thumb:NULL] : nil;
                [self prepared:a data:data thumb:nil duration:0 video:NO temp:nil];
            }
            return;
        }
        long duration = (long)[[asset valueForProperty:ALAssetPropertyDuration] doubleValue];
        AVURLAsset *source = [AVURLAsset URLAssetWithURL:rep.url options:nil];
        AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:source presetName:AVAssetExportPreset640x480];
        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"rg-%.0f-%u.mp4", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random()]];
        export.outputURL = [NSURL fileURLWithPath:temp];
        export.outputFileType = AVFileTypeMPEG4;
        export.shouldOptimizeForNetworkUse = YES;
        // (One export at a time: the queue waits for it.)
        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        [export exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
        dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
        NSData *data = export.status == AVAssetExportSessionStatusCompleted
            ? [NSData dataWithContentsOfFile:temp options:NSDataReadingMappedIfSafe error:NULL] : nil;
        [self prepared:a data:data thumb:nil duration:duration video:YES temp:temp];
    });
}

+ (UIImage *)square:(UIImage *)image side:(CGFloat)side {
    CGSize s = image.size;
    CGFloat scale = side / MIN(s.width, s.height);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
    [image drawInRect:CGRectMake((side - s.width * scale) / 2, (side - s.height * scale) / 2, s.width * scale, s.height * scale)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

// The row of picked ones: each with a ✕, and its state over it.
- (void)showAttachments {
    BOOL had = !self.rgAttach.hidden;
    if (!self.rgAttachments.count) self.rgAsFiles = self.rgFilesApart = NO;   // (1.11.0: the next ones start as photos)
    [self updateSendLook];
    for (UIView *v in [self.rgAttach.subviews copy]) if (v.tag == 9) [v removeFromSuperview];
    CGFloat x = 8, side = 54;
    for (NSUInteger i = 0; i < self.rgAttachments.count; i++) {
        NSDictionary *a = self.rgAttachments[i];
        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(x, 8, side + 6, side + 4)];
        box.tag = 9;
        UIImageView *pic = [[UIImageView alloc] initWithFrame:CGRectMake(0, 4, side, side)];
        pic.image = a[@"thumb"];
        pic.backgroundColor = RGColor(0xc7ced6, 0x2a323c);
        [box addSubview:pic];
        NSString *state = a[@"state"];
        NSString *label = [state isEqualToString:@"preparing"] ? @"..." :
            [state isEqualToString:@"waiting"] ? @"◷" :
            [state isEqualToString:@"processing"] || [state isEqualToString:@"uploading"] ? [NSString stringWithFormat:@"%d%%", (int)roundf([a[@"progress"] floatValue] * 100)] :
            [state isEqualToString:@"error"] ? @"!" : nil;
        if (label) {
            UILabel *l = [[UILabel alloc] initWithFrame:pic.frame];
            l.text = label;
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:15];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0 alpha:[state isEqualToString:@"error"] ? 0.6 : 0.45];
            [box addSubview:l];
        } else if ([a[@"asFile"] boolValue] || [a[@"kind"] isEqual:@"audio"]) {
            // (1.11.0) Sent as a file: says so (1.21.0: a song, its length).
            BOOL song = [a[@"kind"] isEqual:@"audio"];
            long d = [a[@"duration"] longValue];
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 14, side, 14)];
            l.text = song ? [NSString stringWithFormat:@"\u266B %ld:%02ld", d / 60, d % 60] : @"FILE";
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:10];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
            [box addSubview:l];
        } else if ([a[@"kind"] isEqual:@"video"]) {
            long d = [a[@"duration"] longValue];
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 12, side - 3, 14)];
            l.text = [NSString stringWithFormat:@"%ld:%02ld", d / 60, d % 60];
            l.textAlignment = NSTextAlignmentRight;
            l.font = [UIFont boldSystemFontOfSize:11];
            l.textColor = [UIColor whiteColor];
            l.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
            l.shadowOffset = CGSizeMake(0, 1);
            l.backgroundColor = [UIColor clearColor];
            [box addSubview:l];
        }
        if ([a[@"spoiler"] boolValue]) {
            // (1.11.0) Hidden with a spoiler: dimmed, and says so.
            UILabel *l = [[UILabel alloc] initWithFrame:pic.frame];
            l.text = RGL(@"Spoiler");
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:11];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.75];
            [box addSubview:l];
        }
        // (1.11.0) A tap: Edit Photo, the spoiler.
        UIButton *open = [UIButton buttonWithType:UIButtonTypeCustom];
        open.frame = pic.frame;
        open.tag = i;
        [open addTarget:self action:@selector(attachmentTapped:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:open];
        UIButton *remove = [UIButton buttonWithType:UIButtonTypeCustom];
        remove.frame = CGRectMake(side - 16, -4, 26, 26);
        remove.tag = i;
        [remove setImage:[self removeImage] forState:UIControlStateNormal];
        [remove addTarget:self action:@selector(removeAttachment:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:remove];
        [self.rgAttach addSubview:box];
        x += side + 10;
    }
    if ([self attachMoreChoices].count) {
        // (1.11.0) "...": all as files or not, all with a spoiler or not
        // (1.21.0: only when there's a choice).
        UIButton *more = [UIButton buttonWithType:UIButtonTypeCustom];
        more.frame = CGRectMake(x - 2, 12, 44, side);
        more.tag = 9;
        more.accessibilityLabel = RGL(@"More");
        [more setImage:[RGChatViewController moreDots] forState:UIControlStateNormal];
        [more addTarget:self action:@selector(attachMoreTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.rgAttach addSubview:more];
        x += 44;
    }
    self.rgAttach.contentSize = CGSizeMake(x, kAttachHeight);
    if (had != (self.rgAttachments.count > 0)) {
        BOOL atBottom = [self isAtBottom];
        [self layoutForKeyboard];
        if (atBottom) [self scrollToBottom:NO];
    }
}

// A small dark circle with a white ✕.
- (UIImage *)removeImage {
    static UIImage *made;
    if (made) return made;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 26), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor colorWithWhite:0 alpha:0.65] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(5, 5, 16, 16));
    UIBezierPath *x = [UIBezierPath bezierPath];
    [x moveToPoint:CGPointMake(10, 10)]; [x addLineToPoint:CGPointMake(16, 16)];
    [x moveToPoint:CGPointMake(16, 10)]; [x addLineToPoint:CGPointMake(10, 16)];
    x.lineWidth = 1.6;
    x.lineCapStyle = kCGLineCapRound;
    [[UIColor whiteColor] setStroke];
    [x stroke];
    made = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return made;
}

// 1.11.0: three gray dots in a light circle, the row's "...".
+ (UIImage *)moreDots {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(34, 34), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [RGColor(0xdfe4ea, 0x2a323c) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, 34, 34));
    [RGColor(0x6d7884, 0x8b96a2) setFill];
    for (int i = 0; i < 3; i++) CGContextFillEllipseInRect(c, CGRectMake(8 + i * 7.5f, 15, 4, 4));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)attachMoreTapped {
    NSArray *choices = [self attachMoreChoices];
    if (!choices.count) return;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *title in choices) [sheet addButtonWithTitle:title];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachMoreSheet;
    [self.rgInput resignFirstResponder];
    [sheet showInView:self.view];
}

// The "..." sheet's choices for what's attached (none: no "...").
- (NSArray *)attachMoreChoices {
    NSMutableArray *sheet = [NSMutableArray array];
    if (!self.rgAttachments.count) return sheet;
    // (1.18.1: only to a kind that may be sent.)
    BOOL asMedia = [self may:@"photos"] || [self may:@"videos"];
    // (1.21.0: songs and files picked as files stay what they are)
    BOOL songs = NO, fixed = NO;
    for (NSDictionary *a in self.rgAttachments) { if ([a[@"kind"] isEqual:@"audio"]) songs = YES; if ([a[@"fixed"] boolValue]) fixed = YES; }
    if (!songs && !fixed && (self.rgAsFiles ? asMedia : [self may:@"files"]))
        [sheet addObject:self.rgAsFiles ? RGL(@"Send as Photos and Videos") : RGL(@"Send as Files")];
    // (1.12.0) Files: a group (one message, like Telegram's), or one by one.
    if ((self.rgAsFiles || songs) && self.rgAttachments.count > 1) [sheet addObject:self.rgFilesApart ? RGL(@"Send as a Group") : RGL(@"Send Separately")];
    if (!self.rgAsFiles && !songs) {
        BOOL all = YES;
        for (NSDictionary *a in self.rgAttachments) if (![a[@"spoiler"] boolValue]) all = NO;
        [sheet addObject:all ? RGL(@"Remove All Spoilers") : RGL(@"Hide All with Spoiler")];
    }
    return sheet;
}

- (void)attachmentTapped:(UIButton *)b {
    if (b.tag >= (NSInteger)self.rgAttachments.count) return;
    NSMutableDictionary *a = self.rgAttachments[b.tag];
    if ([a[@"asFile"] boolValue] || [a[@"kind"] isEqual:@"audio"]) { [self attachMoreTapped]; return; }   // (files, songs: only the row's choices)
    self.rgSheetAttachment = a;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    if ([a[@"kind"] isEqual:@"photo"] && [a[@"local"] isKindOfClass:[NSString class]]) [sheet addButtonWithTitle:RGL(@"Edit Photo")];
    [sheet addButtonWithTitle:[a[@"spoiler"] boolValue] ? RGL(@"Remove Spoiler") : RGL(@"Hide with Spoiler")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachItemSheet;
    [self.rgInput resignFirstResponder];
    [sheet showInView:self.view];
}

// All of them as files, or back to photos and videos: each goes up again
// (library ones from the original, the camera's from what was made).
- (void)setAsFiles:(BOOL)on {
    self.rgAsFiles = on;
    for (NSMutableDictionary *a in [self.rgAttachments copy]) {
        if ([a[@"asFile"] boolValue] == on || [a[@"fixed"] boolValue] || [a[@"kind"] isEqual:@"audio"]) continue;
        NSUInteger at = [self.rgAttachments indexOfObjectIdenticalTo:a];
        if (at == NSNotFound) continue;
        BOOL video = [a[@"kind"] isEqual:@"video"];
        ALAsset *asset = a[@"asset"];
        NSString *file = RGStrOrNil(a[@"file"]);
        if (!asset && !file) {   // (the camera's, still being made)
            if (on) a[@"pendingFile"] = @YES; else [a removeObjectForKey:@"pendingFile"];
            continue;
        }
        NSMutableDictionary *n = [@{ @"kind": video ? @"video" : @"photo", @"state": @"preparing" } mutableCopy];
        if (a[@"thumb"]) n[@"thumb"] = a[@"thumb"];
        if (a[@"duration"]) n[@"duration"] = a[@"duration"];
        // (Its file is copied before the old one goes with its upload.)
        NSString *copy = nil;
        if (!asset) {
            copy = [[RGOutbox folder] stringByAppendingPathComponent:[NSString stringWithFormat:@"%.0f-%u.%@",
                [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), video ? @"mp4" : @"jpg"]];
            if (![[NSFileManager defaultManager] copyItemAtPath:file toPath:copy error:NULL]) copy = nil;
            if (!copy) continue;
        }
        [[RGOutbox shared] drop:a];
        [self.rgAttachments replaceObjectAtIndex:at withObject:n];
        if (asset) {
            if (on) [self copyAsset:asset into:n]; else [self prepareAsset:asset into:n];
        } else if (on) {
            n[@"asFile"] = @YES;
            n[@"fileName"] = video ? @"video.mp4" : @"photo.jpg";
            n[@"file"] = copy;
            n[@"state"] = @"uploading";
            [[RGOutbox shared] upload:n chat:self.rgChatId];
        } else {
            dispatch_async([RGChatViewController prepQueue], ^{
                NSData *data = [NSData dataWithContentsOfFile:copy];
                [self prepared:n data:data thumb:nil duration:[n[@"duration"] longValue] video:video temp:nil];
                [[NSFileManager defaultManager] removeItemAtPath:copy error:NULL];
            });
        }
    }
    [self showAttachments];
}

// 1.11.0: the photo in the editor; an edited one takes its place (and
// goes up again: the old upload is dropped).
- (void)editAttachment:(NSMutableDictionary *)a {
    if (!a || [self.rgAttachments indexOfObjectIdenticalTo:a] == NSNotFound) return;
    UIImage *image = [a[@"local"] isKindOfClass:[NSString class]] ? [UIImage imageWithContentsOfFile:a[@"local"]] : nil;
    if (!image) return;
    [self.rgInput resignFirstResponder];
    __weak RGChatViewController *weakSelf = self;
    RGPhotoEditor *editor = [[RGPhotoEditor alloc] initWithImage:image done:^(UIImage *edited) {
        RGChatViewController *me = weakSelf;
        NSUInteger at = [me.rgAttachments indexOfObjectIdenticalTo:a];
        if (!me || at == NSNotFound) return;
        NSMutableDictionary *n = [@{ @"kind": @"photo", @"state": @"preparing" } mutableCopy];
        n[@"thumb"] = [RGChatViewController square:edited side:112];
        if (a[@"spoiler"]) n[@"spoiler"] = a[@"spoiler"];
        [[RGOutbox shared] drop:a];
        [me.rgAttachments replaceObjectAtIndex:at withObject:n];
        [me showAttachments];
        dispatch_async([RGChatViewController prepQueue], ^{
            NSData *data = UIImageJPEGRepresentation(edited, 0.85f);
            [me prepared:n data:data thumb:nil duration:0 video:NO temp:nil];
        });
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)removeAttachment:(UIButton *)b {
    if (b.tag < (NSInteger)self.rgAttachments.count) {
        [[RGOutbox shared] drop:self.rgAttachments[b.tag]];
        [self.rgAttachments removeObjectAtIndex:b.tag];
    }
    [self showAttachments];
}

@end
