// Carregado por /usr/bin/perl: desde o macOS 15.4 só processos da Apple podem ler
// o "Now Playing" do sistema. Escreve um JSON por linha no stdout e lê comandos do stdin.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*MRGetInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
static void (*MRGetIsPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*MRGetClient)(dispatch_queue_t, void (^)(id));
static CFStringRef (*MRClientBundle)(id);
static CFStringRef (*MRClientParentBundle)(id);
static Boolean (*MRSendCommand)(int, CFDictionaryRef);
static void (*MRSetElapsed)(double);
static void (*MRRegister)(dispatch_queue_t);

static NSString *lastLine;
static NSData *lastArtwork;
static BOOL artworkSent;
static NSUInteger generation;

static void emit(NSDictionary *info, BOOL playing, NSString *bundle) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSString *(^key)(NSString *) = ^(NSString *k) {
        return [@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:k];
    };
    NSDictionary *fields = @{@"title": @"Title", @"artist": @"Artist", @"album": @"Album",
                             @"duration": @"Duration", @"elapsed": @"ElapsedTime", @"rate": @"PlaybackRate"};
    for (NSString *name in fields) {
        id value = info[key(fields[name])];
        if ([value isKindOfClass:NSNumber.class] && !isfinite([value doubleValue])) continue;
        if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) out[name] = value;
    }
    NSDate *stamp = info[key(@"Timestamp")];
    if ([stamp isKindOfClass:NSDate.class]) out[@"timestamp"] = @(stamp.timeIntervalSince1970);
    out[@"playing"] = @(playing);
    if (bundle) out[@"bundle"] = bundle;

    NSData *art = info[key(@"ArtworkData")];
    if (![art isKindOfClass:NSData.class] || art.length == 0) art = nil;
    BOOL artChanged = !artworkSent || !(art == lastArtwork || [art isEqualToData:lastArtwork]);
    if (artChanged) out[@"artwork"] = art ? [art base64EncodedStringWithOptions:0] : @"";

    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil];
    if (!json) return;
    NSString *line = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    if (!artChanged && [line isEqualToString:lastLine]) return;
    lastLine = line;
    lastArtwork = art;
    artworkSent = YES;
    fputs(line.UTF8String, stdout);
    fputc('\n', stdout);
    if (fflush(stdout) != 0) exit(0);
}

static void fetch(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    NSUInteger mine = ++generation;
    MRGetClient(q, ^(id client) {
        NSString *bundle = nil;
        if (client) {
            bundle = (__bridge NSString *)MRClientParentBundle(client);
            if (!bundle.length) bundle = (__bridge NSString *)MRClientBundle(client);
        }
        MRGetIsPlaying(q, ^(Boolean playing) {
            MRGetInfo(q, ^(CFDictionaryRef info) {
                if (mine == generation) emit((__bridge NSDictionary *)info, playing, bundle);
            });
        });
    });
}

static void scheduleFetch(void) {
    // A capa chega muitas vezes depois do título, por isso volta a ler um pouco mais tarde.
    for (NSNumber *delay in @[@0.05, @0.6, @2.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ fetch(); });
    }
}

static void handle(NSString *line) {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    NSString *cmd = parts.firstObject;
    if ([cmd isEqualToString:@"toggle"]) MRSendCommand(2, NULL);
    else if ([cmd isEqualToString:@"next"]) MRSendCommand(4, NULL);
    else if ([cmd isEqualToString:@"previous"]) MRSendCommand(5, NULL);
    else if ([cmd isEqualToString:@"seek"] && parts.count > 1) MRSetElapsed(parts[1].doubleValue);
    scheduleFetch(); // "refresh" só faz isto
    // Se o comando foi ignorado, repete o estado real para a app corrigir a posição.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        lastLine = nil;
        fetch();
    });
}

__attribute__((visibility("default"))) void toca_run(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mr) exit(2);
    MRGetInfo = dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    MRGetIsPlaying = dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    MRGetClient = dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
    MRClientBundle = dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
    MRClientParentBundle = dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier");
    MRSendCommand = dlsym(mr, "MRMediaRemoteSendCommand");
    MRSetElapsed = dlsym(mr, "MRMediaRemoteSetElapsedTime");
    MRRegister = dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!MRGetInfo || !MRGetIsPlaying || !MRGetClient || !MRClientBundle || !MRClientParentBundle ||
        !MRSendCommand || !MRSetElapsed || !MRRegister) exit(3);

    MRRegister(dispatch_get_main_queue());
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) { scheduleFetch(); }];
    }

    [NSThread detachNewThreadWithBlock:^{
        char buffer[256];
        while (fgets(buffer, sizeof buffer, stdin)) {
            NSString *line = [@(buffer) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{ handle(line); });
        }
        exit(0); // a app fechou
    }];

    fetch();
    CFRunLoopRun();
}
