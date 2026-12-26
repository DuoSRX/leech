// Queues `magnet:` links, `.torrent` files (LaunchServices & drag-and-drop), right-clicks,
// native menu bar commands, and provides native macOS file/folder pickers, Finder reveal,
// clipboard, and completion notifications.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    OPEN_NONE = 0,
    OPEN_URL = 1,
    OPEN_FILE = 2,
    OPEN_DROPPED = 3,
    OPEN_RIGHT_CLICK = 4,
    OPEN_MENU_CMD = 5,
};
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

static uint64_t copy_nsstring(NSString *text, uint8_t *out, size_t cap) {
    NSData *data = checked_utf8(text, cap);
    if (!data || !out) return 0;
    [data getBytes:out length:data.length];
    return data.length;
}

uint64_t transfuse_macos_open_home(uint8_t *out, size_t cap) {
    @autoreleasepool {
        return copy_nsstring(NSHomeDirectory(), out, cap);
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

@interface TransfuseOpenHandler : NSObject
@end

@implementation TransfuseOpenHandler
- (void)openURL:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    push_item(OPEN_URL, [event paramDescriptorForKeyword:keyDirectObject].stringValue);
}

- (void)openFiles:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSAppleEventDescriptor *files = [[event paramDescriptorForKeyword:keyDirectObject] coerceToDescriptorType:typeAEList];
    NSInteger n = MIN(files.numberOfItems, (NSInteger)MAX_ITEMS + 1);
    for (NSInteger i = 1; i <= n; i++) {
        NSURL *url = [files descriptorAtIndex:i].fileURLValue;
        push_item(OPEN_FILE, url.isFileURL ? url.path : nil);
    }
}

- (void)menuAction:(id)sender {
    if (![sender isKindOfClass:[NSMenuItem class]]) return;
    NSString *cmd = ((NSMenuItem *)sender).representedObject;
    if ([cmd isKindOfClass:[NSString class]] && cmd.length > 0) {
        push_item(OPEN_MENU_CMD, cmd);
    }
}
@end

// Drag-and-drop support attached dynamically to the Transfuse window's contentView.
static NSDragOperation transfuse_dragging_entered(id self, SEL _cmd, id<NSDraggingInfo> sender) {
    (void)self;
    (void)_cmd;
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    for (NSURL *u in urls) {
        if ([u.pathExtension.lowercaseString isEqualToString:@"torrent"]) {
            return NSDragOperationCopy;
        }
    }
    return NSDragOperationNone;
}

static BOOL transfuse_perform_drag(id self, SEL _cmd, id<NSDraggingInfo> sender) {
    (void)self;
    (void)_cmd;
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    BOOL accepted = NO;
    for (NSURL *u in urls) {
        if (u.isFileURL && [u.pathExtension.lowercaseString isEqualToString:@"torrent"]) {
            push_item(OPEN_FILE, u.path);
            accepted = YES;
        }
    }
    return accepted;
}

static void attach_window_features(NSWindow *win, TransfuseOpenHandler *handler) {
    if (!win) return;
    NSView *cv = win.contentView;
    if (cv) {
        Class cls = [cv class];
        if (!class_getInstanceMethod(cls, @selector(draggingEntered:))) {
            class_addMethod(cls, @selector(draggingEntered:), (IMP)transfuse_dragging_entered, "Q@:@");
        }
        if (!class_getInstanceMethod(cls, @selector(performDragOperation:))) {
            class_addMethod(cls, @selector(performDragOperation:), (IMP)transfuse_perform_drag, "B@:@");
        }
        [cv registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }

    static bool menu_installed = false;
    if (!menu_installed && NSApp.mainMenu) {
        menu_installed = true;
        NSMenu *mainMenu = NSApp.mainMenu;

        // Add Settings... and intercept Quit in the Application menu.
        if (mainMenu.numberOfItems > 0) {
            NSMenu *appMenu = [mainMenu itemAtIndex:0].submenu;
            if (appMenu) {
                NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                                  action:@selector(menuAction:)
                                                           keyEquivalent:@","];
                settings.target = handler;
                settings.representedObject = @"settings";
                NSInteger at = MIN((NSInteger)1, appMenu.numberOfItems);
                [appMenu insertItem:settings atIndex:at];
                [appMenu insertItem:[NSMenuItem separatorItem] atIndex:at + 1];
                for (NSMenuItem *it in appMenu.itemArray) {
                    if ([it.keyEquivalent isEqualToString:@"q"] && it.action == @selector(terminate:)) {
                        it.target = handler;
                        it.action = @selector(menuAction:);
                        it.representedObject = @"quit";
                    }
                }
            }
        }

        // File menu
        NSMenuItem *fileRoot = [[NSMenuItem alloc] initWithTitle:@"File" action:nil keyEquivalent:@""];
        NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
        NSMenuItem *addMag = [[NSMenuItem alloc] initWithTitle:@"Add Magnet Link…" action:@selector(menuAction:) keyEquivalent:@"n"];
        addMag.target = handler;
        addMag.representedObject = @"add_magnet";
        [fileMenu addItem:addMag];

        NSMenuItem *openTor = [[NSMenuItem alloc] initWithTitle:@"Open .torrent…" action:@selector(menuAction:) keyEquivalent:@"o"];
        openTor.target = handler;
        openTor.representedObject = @"open_torrent";
        [fileMenu addItem:openTor];

        [fileMenu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *reveal = [[NSMenuItem alloc] initWithTitle:@"Reveal in Finder" action:@selector(menuAction:) keyEquivalent:@"R"];
        reveal.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
        reveal.target = handler;
        reveal.representedObject = @"reveal";
        [fileMenu addItem:reveal];

        fileRoot.submenu = fileMenu;
        NSInteger fileAt = MIN((NSInteger)1, mainMenu.numberOfItems);
        [mainMenu insertItem:fileRoot atIndex:fileAt];

        // Transfers menu
        NSMenuItem *trRoot = [[NSMenuItem alloc] initWithTitle:@"Transfers" action:nil keyEquivalent:@""];
        NSMenu *trMenu = [[NSMenu alloc] initWithTitle:@"Transfers"];

        NSMenuItem *pauseAll = [[NSMenuItem alloc] initWithTitle:@"Pause All" action:@selector(menuAction:) keyEquivalent:@""];
        pauseAll.target = handler;
        pauseAll.representedObject = @"pause_all";
        [trMenu addItem:pauseAll];

        NSMenuItem *resumeAll = [[NSMenuItem alloc] initWithTitle:@"Resume All" action:@selector(menuAction:) keyEquivalent:@""];
        resumeAll.target = handler;
        resumeAll.representedObject = @"resume_all";
        [trMenu addItem:resumeAll];

        [trMenu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *keys = [[NSMenuItem alloc] initWithTitle:@"Keyboard Shortcuts…" action:@selector(menuAction:) keyEquivalent:@"/"];
        keys.target = handler;
        keys.representedObject = @"shortcuts";
        [trMenu addItem:keys];

        trRoot.submenu = trMenu;
        [mainMenu insertItem:trRoot atIndex:MIN(fileAt + 1, mainMenu.numberOfItems)];
    }
}

static void take_events(TransfuseOpenHandler *handler) {
    NSAppleEventManager *events = NSAppleEventManager.sharedAppleEventManager;
    [events setEventHandler:handler andSelector:@selector(openURL:withReply:)
              forEventClass:kInternetEventClass andEventID:kAEGetURL];
    [events setEventHandler:handler andSelector:@selector(openFiles:withReply:)
              forEventClass:kCoreEventClass andEventID:kAEOpenDocuments];
}

void transfuse_macos_open_install(void) {
    static TransfuseOpenHandler *handler;
    static dispatch_once_t once;
    @autoreleasepool {
        dispatch_once(&once, ^{
            handler = [TransfuseOpenHandler new];
            [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(NSNotification *note) {
                (void)note;
                take_events(handler);
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(NSNotification *note) {
                NSWindow *w = [note.object isKindOfClass:[NSWindow class]] ? (NSWindow *)note.object : nil;
                attach_window_features(w, handler);
            }];
            [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskRightMouseDown
                                                  handler:^NSEvent *(NSEvent *event) {
                NSWindow *win = event.window;
                NSView *cv = win.contentView;
                if (!win || !cv) return event;
                NSPoint pt = [cv convertPoint:event.locationInWindow fromView:nil];
                CGFloat h = cv.bounds.size.height;
                CGFloat x = pt.x;
                CGFloat y = cv.isFlipped ? pt.y : (h - pt.y);
                // If right-clicking inside the transfer queue list, synthesize a left click first
                // so Blood's UI selects the exact scrolled card before the context menu opens.
                if (x >= 12.0 && x <= 368.0 && y >= 132.0 && y <= h - 252.0) {
                    NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                       location:event.locationInWindow
                                                  modifierFlags:0
                                                      timestamp:event.timestamp
                                                   windowNumber:win.windowNumber
                                                        context:nil
                                                    eventNumber:0
                                                     clickCount:1
                                                       pressure:1.0];
                    NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
                                                     location:event.locationInWindow
                                                modifierFlags:0
                                                    timestamp:event.timestamp
                                                 windowNumber:win.windowNumber
                                                      context:nil
                                                  eventNumber:0
                                                   clickCount:1
                                                     pressure:0.0];
                    [win sendEvent:down];
                    [win sendEvent:up];
                }
                char coords[64];
                snprintf(coords, sizeof(coords), "%d,%d", (int)x, (int)y);
                push_item(OPEN_RIGHT_CLICK, [NSString stringWithUTF8String:coords]);
                return nil;
            }];
        });
        take_events(handler);
    }
}

uint64_t transfuse_macos_open_poll(uint8_t *out, size_t cap) {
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

uint64_t transfuse_macos_open_pick_torrent(uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = YES;
        panel.canChooseDirectories = NO;
        panel.allowsMultipleSelection = NO;
        panel.title = @"Open Torrent File";
        panel.prompt = @"Add";
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        panel.allowedFileTypes = @[@"torrent"];
#pragma clang diagnostic pop
        if ([panel runModal] == NSModalResponseOK && panel.URL.isFileURL) {
            return copy_nsstring(panel.URL.path, out, cap);
        }
        return 0;
    }
}

uint64_t transfuse_macos_open_pick_dir(const uint8_t *initial, size_t init_len, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = NO;
        panel.canChooseDirectories = YES;
        panel.canCreateDirectories = YES;
        panel.allowsMultipleSelection = NO;
        panel.title = @"Choose Default Download Folder";
        panel.prompt = @"Select";
        if (initial && init_len > 0) {
            NSString *dir = [[NSString alloc] initWithBytes:initial length:init_len encoding:NSUTF8StringEncoding];
            if (dir.length > 0) {
                panel.directoryURL = [NSURL fileURLWithPath:dir isDirectory:YES];
            }
        }
        if ([panel runModal] == NSModalResponseOK && panel.URL.isFileURL) {
            return copy_nsstring(panel.URL.path, out, cap);
        }
        return 0;
    }
}

int32_t transfuse_macos_open_reveal(const uint8_t *path, size_t len) {
    @autoreleasepool {
        if (!path || len == 0) return -1;
        NSString *str = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding];
        if (!str.length) return -1;
        NSFileManager *fm = NSFileManager.defaultManager;
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:str isDirectory:&isDir]) {
            NSURL *url = [NSURL fileURLWithPath:str isDirectory:isDir];
            if (isDir) {
                return [NSWorkspace.sharedWorkspace openURL:url] ? 0 : -1;
            }
            [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
            return 0;
        }
        // Fallback to parent directory if the file hasn't been created yet.
        NSString *parent = [str stringByDeletingLastPathComponent];
        if (parent.length > 0 && [fm fileExistsAtPath:parent isDirectory:&isDir] && isDir) {
            return [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:parent isDirectory:YES]] ? 0 : -1;
        }
        return -1;
    }
}

int32_t transfuse_macos_open_copy(const uint8_t *text, size_t len) {
    @autoreleasepool {
        if (!text || len == 0) return -1;
        NSString *str = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
        if (!str) return -1;
        NSPasteboard *pb = NSPasteboard.generalPasteboard;
        [pb clearContents];
        return [pb setString:str forType:NSPasteboardTypeString] ? 0 : -1;
    }
}

uint64_t transfuse_macos_open_paste(uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSString *str = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        if (!str) return 0;
        return copy_nsstring(str, out, cap);
    }
}

void transfuse_macos_open_notify(const uint8_t *title, size_t tlen, const uint8_t *body, size_t blen) {
    @autoreleasepool {
        // UNUserNotificationCenter throws if invoked from an unbundled CLI/test process.
        if (!NSBundle.mainBundle.bundleIdentifier.length) return;
        NSString *t = title && tlen ? [[NSString alloc] initWithBytes:title length:tlen encoding:NSUTF8StringEncoding] : @"Transfuse";
        NSString *b = body && blen ? [[NSString alloc] initWithBytes:body length:blen encoding:NSUTF8StringEncoding] : @"";
        UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
        static dispatch_once_t authOnce;
        dispatch_once(&authOnce, ^{
            [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                                  completionHandler:^(BOOL granted, NSError *err) {
                (void)granted;
                (void)err;
            }];
        });
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = t ?: @"Transfuse";
        content.body = b ?: @"";
        content.sound = UNNotificationSound.defaultSound;
        UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:[NSUUID UUID].UUIDString
                                                                          content:content
                                                                          trigger:nil];
        [center addNotificationRequest:req withCompletionHandler:nil];
    }
}

void transfuse_macos_open_ensure_access(const uint8_t *path, size_t len) {
    @autoreleasepool {
        // Trigger macOS TCC folder permission prompt cleanly on the main thread when bundled.
        if (!NSBundle.mainBundle.bundleIdentifier.length || !path || len == 0) return;
        NSString *dir = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding];
        if (!dir.length) return;
        NSError *err = nil;
        (void)[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:&err];
    }
}

int32_t transfuse_macos_open_test_send(uint32_t kind, const uint8_t *items, size_t len) {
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

// Pass the capability as a single argument, never through a shell.
int32_t transfuse_macos_open_stream(const uint8_t *url, size_t length,
                                   const uint8_t *player, size_t playerLength) {
    @autoreleasepool {
        NSString *link = [[NSString alloc] initWithBytes:url length:length encoding:NSUTF8StringEncoding];
        NSString *choice = [[NSString alloc] initWithBytes:player length:playerLength encoding:NSUTF8StringEncoding];
        if (![link hasPrefix:@"http://127.0.0.1:"]) return -1;
        if ([choice isEqualToString:@"auto"]) {
            NSFileManager *files = NSFileManager.defaultManager;
            if ([files fileExistsAtPath:@"/Applications/IINA.app"]) choice = @"iina";
            else if ([files fileExistsAtPath:@"/Applications/VLC.app"]) choice = @"vlc";
            else choice = @"open";
        }
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
        if ([choice isEqualToString:@"iina"]) task.arguments = @[@"-a", @"IINA", link];
        else if ([choice isEqualToString:@"vlc"]) task.arguments = @[@"-a", @"VLC", link];
        else if ([choice isEqualToString:@"open"]) task.arguments = @[link];
        else return -1;
        if (![task launchAndReturnError:NULL]) return -1;
        [task waitUntilExit];
        return task.terminationStatus == 0 ? 0 : -1;
    }
}
