// Queues the `magnet:` links and `.torrent` files that LaunchServices asks this app to open.
// `src/macos_open.blood` declares these functions and drains the queue on the window's tick.
#import <AppKit/AppKit.h>
#import <os/lock.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { OPEN_NONE = 0, OPEN_URL = 1, OPEN_FILE = 2, OPEN_DROPPED = 3 };
// Any web page can fire magnet: links, so both the number and the size of waiting items are bounded.
enum { MAX_ITEMS = 64, MAX_BYTES = 65536 };

typedef struct {
    uint8_t *bytes;
    uint32_t len;
    uint32_t kind;
} OpenItem;

static os_unfair_lock g_lock = OS_UNFAIR_LOCK_INIT;
static OpenItem g_ring[MAX_ITEMS];
static uint32_t g_head, g_count;
// Something was refused since the last poll that said so.
static bool g_dropped;

// NSString can contain NULs. Never turn an invalid event into a valid prefix.
// Bound the UTF-16 length before allocating the UTF-8 representation.
static NSData *checked_utf8(NSString *text, size_t cap) {
    if (!text.length || text.length > cap) return nil;
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length || data.length > cap || memchr(data.bytes, 0, data.length)) return nil;
    return data;
}

uint64_t leech_macos_open_home(uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSData *home = checked_utf8(NSHomeDirectory(), cap);
        if (!home || !out) return 0;
        [home getBytes:out length:home.length];
        return home.length;
    }
}

static void push_item(uint32_t kind, NSString *text) {
    NSData *data = checked_utf8(text, MAX_BYTES);
    size_t len = data.length;
    uint8_t *copy = len ? malloc(len) : NULL;
    if (copy) [data getBytes:copy length:len];
    os_unfair_lock_lock(&g_lock);
    if (copy && g_count < MAX_ITEMS) {
        g_ring[(g_head + g_count) % MAX_ITEMS] = (OpenItem){ copy, (uint32_t)len, kind };
        g_count += 1;
        copy = NULL;
    } else {
        g_dropped = true;
    }
    os_unfair_lock_unlock(&g_lock);
    free(copy);
}

@interface LeechOpenHandler : NSObject
@end

@implementation LeechOpenHandler
- (void)openURL:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    push_item(OPEN_URL, [event paramDescriptorForKeyword:keyDirectObject].stringValue);
}

- (void)openFiles:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    // One file arrives as itself or as a list of one.
    NSAppleEventDescriptor *files = [[event paramDescriptorForKeyword:keyDirectObject] coerceToDescriptorType:typeAEList];
    // One item past the bound is enough to record that some were refused.
    NSInteger n = MIN(files.numberOfItems, (NSInteger)MAX_ITEMS + 1);
    for (NSInteger i = 1; i <= n; i++) {
        NSURL *url = [files descriptorAtIndex:i].fileURLValue;
        push_item(OPEN_FILE, url.isFileURL ? url.path : nil);
    }
}
@end

static void take_events(LeechOpenHandler *handler) {
    NSAppleEventManager *events = NSAppleEventManager.sharedAppleEventManager;
    [events setEventHandler:handler andSelector:@selector(openURL:withReply:)
              forEventClass:kInternetEventClass andEventID:kAEGetURL];
    [events setEventHandler:handler andSelector:@selector(openFiles:withReply:)
              forEventClass:kCoreEventClass andEventID:kAEOpenDocuments];
}

/// Takes over both events. Call it on the main thread before the first window opens: that finishes
/// launching the app, and the event that started it follows at once.
void leech_macos_open_install(void) {
    static LeechOpenHandler *handler;
    static dispatch_once_t once;
    @autoreleasepool {
        dispatch_once(&once, ^{
            handler = [LeechOpenHandler new];
            // AppKit replaces a document handler installed before it starts to launch with its own, which
            // shows an alert that this app cannot open documents. One installed from here on stays.
            [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(NSNotification *note) {
                (void)note;
                take_events(handler);
            }];
        });
        take_events(handler);
    }
}

/// Moves the oldest item into `out` and returns its kind in the high and its length in the low 32 bits.
/// 0 means nothing waits. OPEN_DROPPED comes once after the items, if any was refused or did not fit.
uint64_t leech_macos_open_poll(uint8_t *out, size_t cap) {
    OpenItem item = { NULL, 0, OPEN_NONE };
    os_unfair_lock_lock(&g_lock);
    if (g_count > 0) {
        item = g_ring[g_head];
        g_head = (g_head + 1) % MAX_ITEMS;
        g_count -= 1;
    } else if (g_dropped) {
        g_dropped = false;
        item.kind = OPEN_DROPPED;
    }
    os_unfair_lock_unlock(&g_lock);
    if (item.len > cap || (item.len && !out)) {
        item.kind = OPEN_DROPPED;
        item.len = 0;
    }
    if (item.len > 0) memcpy(out, item.bytes, item.len);
    free(item.bytes);
    return (uint64_t)item.kind << 32 | item.len;
}

/// For tests: sends this process the event LaunchServices would, through the installed handlers. `items`
/// are separated by newlines; a URL event takes one. Returns the OSErr of the dispatch.
int32_t leech_macos_open_test_send(uint32_t kind, const uint8_t *items, size_t len) {
    @autoreleasepool {
        NSString *text = [[NSString alloc] initWithBytes:items length:len encoding:NSUTF8StringEncoding];
        if (!text) return paramErr;
        bool url = kind == OPEN_URL;
        NSAppleEventDescriptor *event =
            [NSAppleEventDescriptor appleEventWithEventClass:url ? kInternetEventClass : kCoreEventClass
                                                     eventID:url ? kAEGetURL : kAEOpenDocuments
                                            targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor
                                                    returnID:kAutoGenerateReturnID
                                               transactionID:kAnyTransactionID];
        NSAppleEventDescriptor *direct;
        if (url) {
            direct = [NSAppleEventDescriptor descriptorWithString:text];
        } else {
            direct = [NSAppleEventDescriptor listDescriptor];
            for (NSString *path in [text componentsSeparatedByString:@"\n"]) {
                NSURL *file = [NSURL fileURLWithPath:path];
                [direct insertDescriptor:[NSAppleEventDescriptor descriptorWithFileURL:file] atIndex:0];
            }
        }
        [event setParamDescriptor:direct forKeyword:keyDirectObject];
        AppleEvent reply = { typeNull, NULL };
        OSErr err = [NSAppleEventManager.sharedAppleEventManager dispatchRawAppleEvent:event.aeDesc
                                                                         withRawReply:&reply
                                                                        handlerRefCon:&reply];
        AEDisposeDesc(&reply);
        return err;
    }
}
