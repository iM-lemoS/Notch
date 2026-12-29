// Loaded by /usr/bin/perl: since macOS 15.4 only Apple processes can read the
// system's Now Playing. Writes one JSON object per line to stdout and reads commands from stdin.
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
// One app at a time. Optional: without these, only the list of sources is lost.
static id (*MRLocalOrigin)(void);
static void (*MRGetClients)(dispatch_queue_t, void (^)(NSArray *));
static int (*MRClientPID)(id);
static void (*MRGetClientInfo)(id client, id origin, BOOL artwork, dispatch_queue_t, void (^)(NSDictionary *));
static void (*MRGetClientState)(id client, id origin, dispatch_queue_t, void (^)(unsigned));

static NSString *lastLine;
static NSData *lastArtwork;
static BOOL artworkSent;
static NSUInteger generation;
static NSString *lastSources;
static NSUInteger sourcesGeneration;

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

/// Every app with something to play, not only the one macOS considers current.
static void fetchSources(void) {
    if (!MRGetClients) return;
    dispatch_queue_t q = dispatch_get_main_queue();
    NSUInteger mine = ++sourcesGeneration;
    MRGetClients(q, ^(NSArray *clients) {
        NSMutableDictionary<NSNumber *, NSMutableDictionary *> *found = [NSMutableDictionary dictionary];
        dispatch_group_t group = dispatch_group_create();
        id origin = MRLocalOrigin();
        __block int current = 0;
        dispatch_group_enter(group);
        MRGetClient(q, ^(id client) {
            if (client) current = MRClientPID(client);
            dispatch_group_leave(group);
        });
        for (id client in clients) {
            NSMutableDictionary *out = [NSMutableDictionary dictionaryWithObject:@(MRClientPID(client)) forKey:@"pid"];
            found[out[@"pid"]] = out;
            dispatch_group_enter(group);
            MRGetClientState(client, origin, q, ^(unsigned state) {
                out[@"playing"] = @(state == 1);
                dispatch_group_leave(group);
            });
            dispatch_group_enter(group);
            MRGetClientInfo(client, origin, NO, q, ^(NSDictionary *info) {
                id title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
                if ([title isKindOfClass:NSString.class]) out[@"title"] = title;
                dispatch_group_leave(group);
            });
        }
        dispatch_group_notify(group, q, ^{
            if (mine != sourcesGeneration) return;
            for (NSNumber *pid in found) found[pid][@"current"] = @(pid.intValue == current);
            NSArray *order = [found.allKeys sortedArrayUsingSelector:@selector(compare:)];
            NSDictionary *out = @{@"sources": [found objectsForKeys:order notFoundMarker:[NSMutableDictionary dictionary]]};
            NSData *json = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil];
            NSString *line = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : nil;
            if (!line || [line isEqualToString:lastSources]) return;
            lastSources = line;
            fputs(line.UTF8String, stdout);
            fputc('\n', stdout);
            if (fflush(stdout) != 0) exit(0);
        });
    });
}

/// macOS delivers every command to the current app, even when it is addressed to another one.
/// So this only sends it if the current app is still the intended one.
static void toggleSource(int pid) {
    if (!MRClientPID) return;
    MRGetClient(dispatch_get_main_queue(), ^(id client) {
        if (client && MRClientPID(client) == pid) MRSendCommand(2, NULL);
    });
}

static void scheduleFetch(void) {
    // The cover often arrives after the title, so read again a little later.
    for (NSNumber *delay in @[@0.05, @0.6, @2.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ fetch(); fetchSources(); });
    }
}

static void handle(NSString *line) {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    NSString *cmd = parts.firstObject;
    if ([cmd isEqualToString:@"sources"]) { fetchSources(); return; }
    if ([cmd isEqualToString:@"toggle"] && parts.count > 1) toggleSource(parts[1].intValue);
    else if ([cmd isEqualToString:@"toggle"]) MRSendCommand(2, NULL);
    else if ([cmd isEqualToString:@"next"]) MRSendCommand(4, NULL);
    else if ([cmd isEqualToString:@"previous"]) MRSendCommand(5, NULL);
    else if ([cmd isEqualToString:@"seek"] && parts.count > 1) MRSetElapsed(parts[1].doubleValue);
    scheduleFetch(); // "refresh" does only this
    // If the command was ignored, repeat the real state so the app corrects the position.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        lastLine = nil;
        fetch();
    });
}

__attribute__((visibility("default"))) void notch_run(void) {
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
    MRLocalOrigin = dlsym(mr, "MRMediaRemoteGetLocalOrigin");
    MRClientPID = dlsym(mr, "MRNowPlayingClientGetProcessIdentifier");
    MRGetClientInfo = dlsym(mr, "MRMediaRemoteGetNowPlayingInfoForClient");
    MRGetClientState = dlsym(mr, "MRMediaRemoteGetPlaybackStateForClient");
    if (MRLocalOrigin && MRClientPID && MRGetClientInfo && MRGetClientState)
        MRGetClients = dlsym(mr, "MRMediaRemoteGetNowPlayingClients");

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
        exit(0); // the app quit
    }];

    fetch();
    fetchSources();
    CFRunLoopRun();
}
