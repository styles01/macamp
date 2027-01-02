#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#include <pthread.h>
#include <objc/runtime.h>
#include <dispatch/dispatch.h>
#include <string.h>
#include <stdlib.h>
#include <limits.h>

static int clear_in_menu(NSMenu *menu, NSString *key) {
    int cleared = 0;
    NSArray<NSMenuItem *> *items = [menu.itemArray copy];
    for (NSMenuItem *item in items) {
        if (item.submenu != nil) {
            cleared += clear_in_menu(item.submenu, key);
        }
        NSString *eq = item.keyEquivalent;
        if (eq != nil && [eq isEqualToString:key]) {
            NSEventModifierFlags mods = item.keyEquivalentModifierMask;
            if ((mods & NSEventModifierFlagCommand) != 0) {
                // Detach host item (Blood's g_close_menu_item mutates only its own detached pointer),
                // then insert a fresh plain menu item with NO keyEquivalent at the same index so the menu
                // bar still shows Close/Open/Save while performKeyEquivalent: falls through to Blood v.key handlers.
                NSInteger idx = [menu indexOfItem:item];
                if (idx >= 0) {
                    NSMenuItem *replacement = [[NSMenuItem alloc] initWithTitle:item.title action:item.action keyEquivalent:@""];
                    replacement.target = item.target;
                    replacement.enabled = item.enabled;
                    [menu removeItem:item];
                    [menu insertItem:replacement atIndex:idx];
                    cleared += 1;
                }
            }
        }
    }
    return cleared;
}

int32_t sm_host_clear_menu_key(const char *key) {
    if (key == NULL || key[0] == '\0') return 0;
    NSApplication *app = NSApp;
    if (app == nil || app.mainMenu == nil) return 0;
    NSString *k = [NSString stringWithUTF8String:key];
    return clear_in_menu(app.mainMenu, k);
}

// --- Apple Event open-documents / open-URLs bridge (Finder double-click, `open -a`, Open With) ---
static pthread_mutex_t g_open_mu = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray<NSString *> *g_open_paths = nil;
static id g_open_bridge = nil;
static BOOL g_open_installed = NO;

@interface SmOpenBridge : NSObject
- (void)handleOpenEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply;
@end



static void enqueue_path(NSString *p) {
    if (p == nil || p.length == 0) return;
    pthread_mutex_lock(&g_open_mu);
    if (g_open_paths == nil) g_open_paths = [[NSMutableArray alloc] init];
    if (g_open_paths.count < 512) [g_open_paths addObject:p];
    pthread_mutex_unlock(&g_open_mu);
}

static void extract_and_enqueue(NSAppleEventDescriptor *desc) {
    if (desc == nil) return;
    NSURL *u = nil;
    @try { u = desc.fileURLValue; } @catch (__unused NSException *e) { u = nil; }
    if (u != nil && u.isFileURL) {
        enqueue_path(u.path);
        return;
    }
    NSString *s = nil;
    @try { s = desc.stringValue; } @catch (__unused NSException *e) { s = nil; }
    if (s != nil && s.length > 0) {
        if ([s hasPrefix:@"file://"]) {
            NSURL *fu = [NSURL URLWithString:s];
            if (fu != nil && fu.isFileURL) enqueue_path(fu.path);
        } else if (![s containsString:@"://"]) {
            enqueue_path(s);
        }
    }
}

@implementation SmOpenBridge
- (void)handleOpenEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply {
    (void)reply;
    if (event == nil) return;
    NSAppleEventDescriptor *list = nil;
    @try { list = [event paramDescriptorForKeyword:(AEKeyword)keyDirectObject]; } @catch (__unused NSException *e) { list = nil; }
    if (list == nil) return;
    NSInteger n = 0;
    @try { n = [list numberOfItems]; } @catch (__unused NSException *e) { n = 0; }
    if (n <= 0) {
        extract_and_enqueue(list);
    } else {
        for (NSInteger i = 1; i <= n; i++) {
            NSAppleEventDescriptor *item = nil;
            @try { item = [list descriptorAtIndex:i]; } @catch (__unused NSException *e) { item = nil; }
            extract_and_enqueue(item);
        }
    }
}
@end


static void sm_dc_open_urls(id self, SEL _cmd, NSArray<NSURL *> *urls, id completionHandler) {
    (void)self; (void)_cmd;
    for (NSURL *u in urls) {
        if ([u isKindOfClass:[NSURL class]] && u.isFileURL) enqueue_path(u.path);
    }
    if (completionHandler != nil) {
        void (^cb)(NSArray<NSURL *> *, NSError *) = completionHandler;
        cb(urls != nil ? urls : @[], nil);
    }
}

static id sm_dc_open_document_url(id self, SEL _cmd, NSURL *url, BOOL display, NSError **error) {
    (void)self; (void)_cmd; (void)display;
    if (url != nil && url.isFileURL) enqueue_path(url.path);
    if (error != NULL) *error = nil;
    return nil;
}

static void sm_enqueue_error_urls(NSDictionary *info) {
    if (info == nil) return;
    id u = [info objectForKey:@"NSURLErrorKey"];
    if ([u isKindOfClass:[NSURL class]] && [(NSURL *)u isFileURL]) {
        enqueue_path([(NSURL *)u path]);
    }
    id fp = [info objectForKey:@"NSFilePathErrorKey"];
    if ([fp isKindOfClass:[NSString class]] && [(NSString *)fp length] > 0) {
        enqueue_path((NSString *)fp);
    }
    id det = [info objectForKey:@"NSDetailedErrorsKey"];
    if ([det isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)det) {
            if ([e isKindOfClass:[NSError class]]) sm_enqueue_error_urls([(NSError *)e userInfo]);
        }
    }
    id under = [info objectForKey:@"NSUnderlyingErrorKey"];
    if ([under isKindOfClass:[NSError class]]) {
        sm_enqueue_error_urls([(NSError *)under userInfo]);
    }
}

static void sm_dc_present_error(id self, SEL _cmd, NSError *error) {
    // Cold-start `open -a` / Finder double-click arrives before NSAppleEventManager odoc handler
    // is active: AppKit routes it to NSDocumentController's private batch opener, which rejects
    // non-NSDocument types and calls presentError: with the failing file URLs in NSError.userInfo.
    // Extract those URLs into our playlist open FIFO and never run a modal NSAlert (modal loops
    // inside poll_live freeze Blood's runner). AudioToolbox decodes these files natively.
    (void)self; (void)_cmd;
    if (error != nil) {
        sm_enqueue_error_urls([error userInfo]);
        // Some AppKit batch errors carry only NSFilePathErrorKey at top level under NSPOSIXErrorDomain / NSCocoaErrorDomain.
        NSString *desc = [error localizedDescription];
        (void)desc;
    }
}


static void sm_install_dc_interceptors_once(void) {
    static dispatch_once_t once_token;
    dispatch_once(&once_token, ^{
        Class dc = [NSDocumentController class];
        Method m1 = class_getInstanceMethod(dc, @selector(openURLs:withCompletionHandler:));
        if (m1 != NULL) {
            class_replaceMethod(dc, @selector(openURLs:withCompletionHandler:), (IMP)sm_dc_open_urls, method_getTypeEncoding(m1));
        }
        Method m2 = class_getInstanceMethod(dc, @selector(openDocumentWithContentsOfURL:display:error:));
        if (m2 != NULL) {
            class_replaceMethod(dc, @selector(openDocumentWithContentsOfURL:display:error:), (IMP)sm_dc_open_document_url, method_getTypeEncoding(m2));
        }
        Method m3 = class_getInstanceMethod(dc, @selector(presentError:));
        if (m3 != NULL) {
            class_replaceMethod(dc, @selector(presentError:), (IMP)sm_dc_present_error, method_getTypeEncoding(m3));
        }
    });
}



#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void sm_handle_string_path(const char *buf, size_t len) {
    if (len == 0 || len > 65535) return;
    NSString *s = [[NSString alloc] initWithBytes:buf length:len encoding:NSUTF8StringEncoding];
    if (s == nil || s.length == 0) return;
    if ([s hasPrefix:@"file://"]) {
        NSURL *u = [NSURL URLWithString:s];
        if (u != nil && u.isFileURL) enqueue_path(u.path);
    } else if (![s containsString:@"://"]) {
        enqueue_path(s);
    }
}

static void sm_enqueue_aedesc(AEDesc *d) {
    if (d == NULL || d->descriptorType == typeNull) return;
    if (d->descriptorType == typeFSRef) {
        FSRef fsr;
        if (AEGetDescData(d, &fsr, sizeof(fsr)) == noErr) {
            char path[PATH_MAX];
            if (FSRefMakePath(&fsr, (UInt8 *)path, sizeof(path)) == noErr) enqueue_path([NSString stringWithUTF8String:path]);
        }
        return;
    }
    if (d->descriptorType == typeAlias) {
        AEDesc coerced;
        memset(&coerced, 0, sizeof(coerced));
        if (AECoerceDesc(d, typeFSRef, &coerced) == noErr) {
            FSRef fsr;
            if (AEGetDescData(&coerced, &fsr, sizeof(fsr)) == noErr) {
                char path[PATH_MAX];
                if (FSRefMakePath(&fsr, (UInt8 *)path, sizeof(path)) == noErr) enqueue_path([NSString stringWithUTF8String:path]);
            }
            AEDisposeDesc(&coerced);
        }
        return;
    }
    if (d->descriptorType == (DescType)0x626D726Bu) {
        Size sz = AEGetDescDataSize(d);
        if (sz > 0 && sz < (16 * 1024 * 1024)) {
            void *raw = malloc((size_t)sz);
            if (raw != NULL && AEGetDescData(d, raw, sz) == noErr) {
                NSData *data = [NSData dataWithBytes:raw length:(NSUInteger)sz];
                BOOL stale = NO;
                NSError *err = nil;
                NSURL *u = [NSURL URLByResolvingBookmarkData:data options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:&err];
                if (u != nil && u.isFileURL) enqueue_path(u.path);
            }
            if (raw != NULL) free(raw);
        }
        return;
    }
    // typeFileURL, typeUTF8Text, typeChar: raw descriptor data is a byte string (path or file:// URL).
    Size sz = AEGetDescDataSize(d);
    if (sz > 0 && sz < 65536) {
        char *buf = (char *)calloc((size_t)sz + 1, 1);
        if (buf != NULL && AEGetDescData(d, buf, sz) == noErr) {
            sm_handle_string_path(buf, (size_t)sz);
        }
        free(buf);
    }
}

static OSErr sm_carbon_open_proc(const AppleEvent *ev, AppleEvent *reply, SRefCon refCon) {
    (void)reply; (void)refCon;
    if (ev == NULL) return noErr;
    AEDescList list;
    memset(&list, 0, sizeof(list));
    OSStatus list_err = AEGetParamDesc(ev, keyDirectObject, typeAEList, &list);
    if (list_err == noErr) {
        long n = 0;
        AECountItems(&list, &n);
        for (long i = 1; i <= n; i++) {
            AEDesc item;
            AEKeyword kw;
            memset(&item, 0, sizeof(item));
            if (AEGetNthDesc(&list, i, typeWildCard, &kw, &item) == noErr) {
                sm_enqueue_aedesc(&item);
                AEDisposeDesc(&item);
            }
        }
        AEDisposeDesc(&list);
    } else {
        AEDesc single;
        memset(&single, 0, sizeof(single));
        if (AEGetParamDesc(ev, keyDirectObject, typeWildCard, &single) == noErr) {
            sm_enqueue_aedesc(&single);
            AEDisposeDesc(&single);
        }
    }
    return noErr;
}
#pragma clang diagnostic pop

static void sm_install_carbon_open_handlers(void) {
    // Process-level Carbon handlers catch cold-start odoc before AppKit routes it to NSDocumentController.
    // Re-installed on every loop pass because NSApp finishLaunching / modal loops may re-register AppKit's own.
    AEInstallEventHandler(kCoreEventClass, kAEOpenDocuments, (AEEventHandlerUPP)sm_carbon_open_proc, 0, false);
    AEInstallEventHandler(kCoreEventClass, (AEEventID)0x4755524Cu, (AEEventHandlerUPP)sm_carbon_open_proc, 0, false);
}


static void sm_app_open_files(id self, SEL _cmd, NSApplication *app, NSArray<NSString *> *filenames) {
    (void)self; (void)_cmd; (void)app;
    for (id f in filenames) {
        if ([f isKindOfClass:[NSString class]] && [(NSString *)f length] > 0) {
            enqueue_path((NSString *)f);
        }
    }
    [NSApp replyToOpenOrPrint:NSApplicationDelegateReplySuccess];
}

static BOOL sm_app_open_file(id self, SEL _cmd, NSApplication *app, NSString *filename) {
    (void)self; (void)_cmd; (void)app;
    if (filename != nil && filename.length > 0) enqueue_path(filename);
    return YES;
}

static void sm_app_open_urls(id self, SEL _cmd, NSApplication *app, NSArray<NSURL *> *urls) {
    (void)self; (void)_cmd; (void)app;
    for (NSURL *u in urls) {
        if ([u isKindOfClass:[NSURL class]] && u.isFileURL) enqueue_path(u.path);
    }
}

static void sm_add_app_delegate_open_methods(void) {
    static dispatch_once_t once_token;
    dispatch_once(&once_token, ^{
        // Objective-C classes exist from dylib load, before UiAppDelegate is instantiated in Runner.open.
        Class cls = NSClassFromString(@"UiAppDelegate");
        if (cls == nil) cls = objc_getClass("UiAppDelegate");
        if (cls != nil) {
            class_addMethod(cls, @selector(application:openFiles:), (IMP)sm_app_open_files, "v@:@@");
            class_addMethod(cls, @selector(application:openFile:), (IMP)sm_app_open_file, "B@:@@");
            class_addMethod(cls, @selector(application:openURLs:), (IMP)sm_app_open_urls, "v@:@@");
        }
    });
}


// --- Finder file drag-and-drop onto Main / EQ / Playlist content views ---
// Dedicated queue for .milk / .frag drops targeted at the Visualization window.
static NSMutableArray<NSString *> *g_vis_drop_paths = nil;

static uint64_t sm_enqueue_vis_pasteboard_files(NSPasteboard *pb) {
    if (pb == nil) return 0;
    uint64_t added = 0;
    @try {
        NSArray *objs = [pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        for (id o in objs) {
            if ([o isKindOfClass:[NSURL class]] && [(NSURL *)o isFileURL]) {
                NSString *p = [(NSURL *)o path];
                NSString *ext = [p pathExtension].lowercaseString;
                if ([ext isEqualToString:@"milk"] || [ext isEqualToString:@"frag"]) {
                    pthread_mutex_lock(&g_open_mu);
                    if (g_vis_drop_paths == nil) g_vis_drop_paths = [[NSMutableArray alloc] init];
                    [g_vis_drop_paths addObject:p];
                    pthread_mutex_unlock(&g_open_mu);
                    added++;
                }
            }
        }
    } @catch (__unused NSException *e) {}
    return added;
}

static uint64_t sm_enqueue_pasteboard_files(NSPasteboard *pb) {
    if (pb == nil) return 0;
    uint64_t added = 0;
    @try {
        NSArray *objs = [pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        for (id o in objs) {
            if ([o isKindOfClass:[NSURL class]] && [(NSURL *)o isFileURL]) {
                enqueue_path([(NSURL *)o path]);
                added++;
            }
        }

    } @catch (__unused NSException *e) {}
    return added;
}

uint64_t sm_dnd_test_pasteboard_count(NSPasteboard *pb) {
    return sm_enqueue_pasteboard_files(pb);
}

static NSUInteger sm_view_dragging_entered(id self, SEL _cmd, id sender) {
    (void)self; (void)_cmd;
    @try {
        NSPasteboard *pb = [sender draggingPasteboard];
        NSArray *types = [pb types];
        if ([types containsObject:NSPasteboardTypeFileURL]) {
            return NSDragOperationCopy;
        }
    } @catch (__unused NSException *e) {}
    return NSDragOperationNone;
}

static BOOL sm_view_perform_drag(id self, SEL _cmd, id sender) {
    (void)self; (void)_cmd;
    @try {
        NSPasteboard *pb = [sender draggingPasteboard];
        NSWindow *w = nil;
        if (self != nil && [self isKindOfClass:[NSView class]]) w = [(NSView *)self window];
        BOOL isVis = (w != nil && [[w.title lowercaseString] rangeOfString:@"visualization"].location != NSNotFound);
        uint64_t added = 0;
        if (isVis) {
            added = sm_enqueue_vis_pasteboard_files(pb);
            // Any non-preset files (e.g. audio) dropped on Vis still go to the playlist.
            NSArray *objs = [pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}] ?: @[];
            for (id o in objs) {
                if ([o isKindOfClass:[NSURL class]] && [(NSURL *)o isFileURL]) {
                    NSString *ext = [[(NSURL *)o path] pathExtension].lowercaseString;
                    if (![ext isEqualToString:@"milk"] && ![ext isEqualToString:@"frag"]) {
                        enqueue_path([(NSURL *)o path]);
                        added++;
                    }
                }
            }
        } else {
            added = sm_enqueue_pasteboard_files(pb);
        }
        return added > 0 ? YES : NO;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static NSMutableSet<NSNumber *> *g_dnd_wins = nil;
static uint64_t g_dnd_reg_count = 0;

static void sm_register_dnd_windows(void) {
    @autoreleasepool {
        if (NSApp == nil) return;
        if (g_dnd_wins == nil) g_dnd_wins = [[NSMutableSet alloc] init];
        uint64_t live = 0;
        for (NSWindow *w in [NSApp windows]) {
            if (w == nil || w.contentView == nil) continue;
            NSView *cv = w.contentView;
            Class cls = [cv class];
            class_addMethod(cls, @selector(draggingEntered:), (IMP)sm_view_dragging_entered, "Q@:@");
            class_addMethod(cls, @selector(performDragOperation:), (IMP)sm_view_perform_drag, "B@:@");
            NSNumber *wnum = [NSNumber numberWithInteger:w.windowNumber];
            if (![g_dnd_wins containsObject:wnum]) {
                [cv registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
                [g_dnd_wins addObject:wnum];
            }
            if ([cv respondsToSelector:@selector(performDragOperation:)] && [cv respondsToSelector:@selector(draggingEntered:)]) {
                live++;
            }
        }
        pthread_mutex_lock(&g_open_mu);
        g_dnd_reg_count = live;
        pthread_mutex_unlock(&g_open_mu);
    }
}

uint64_t sm_dnd_registered_count(void) {
    pthread_mutex_lock(&g_open_mu);
    uint64_t n = g_dnd_reg_count;
    pthread_mutex_unlock(&g_open_mu);
    return n;
}

void sm_host_install_open_handler(void) {
    sm_add_app_delegate_open_methods();
    sm_register_dnd_windows();
    sm_install_carbon_open_handlers();
    sm_install_dc_interceptors_once();
    pthread_mutex_lock(&g_open_mu);
    if (g_open_paths == nil) g_open_paths = [[NSMutableArray alloc] init];
    g_open_installed = YES;
    pthread_mutex_unlock(&g_open_mu);
    // Always re-assert the NSAppleEventManager handlers: NSApp finishLaunching (called inside Runner.open)
    // and modal run loops can reinstall AppKit's default odoc handler, which routes to NSDocumentController.
    @autoreleasepool {
        NSAppleEventManager *mgr = [NSAppleEventManager sharedAppleEventManager];
        if (g_open_bridge == nil) g_open_bridge = [[SmOpenBridge alloc] init];
        [mgr setEventHandler:g_open_bridge andSelector:@selector(handleOpenEvent:withReplyEvent:) forEventClass:kCoreEventClass andEventID:kAEOpenDocuments];
        [mgr setEventHandler:g_open_bridge andSelector:@selector(handleOpenEvent:withReplyEvent:) forEventClass:kCoreEventClass andEventID:(AEEventID)0x4755524Cu];
        pthread_mutex_lock(&g_open_mu);
        g_open_installed = YES;
        pthread_mutex_unlock(&g_open_mu);
    }
}

uint64_t sm_host_open_count(void) {
    sm_host_install_open_handler();
    pthread_mutex_lock(&g_open_mu);
    uint64_t n = (uint64_t)(g_open_paths == nil ? 0 : g_open_paths.count);
    pthread_mutex_unlock(&g_open_mu);
    return n;
}

uint64_t sm_host_pop_open_path(char *buf, uint64_t cap) {
    if (buf == NULL || cap == 0) return 0;
    pthread_mutex_lock(&g_open_mu);
    if (g_open_paths == nil || g_open_paths.count == 0) {
        pthread_mutex_unlock(&g_open_mu);
        buf[0] = '\0';
        return 0;
    }
    NSString *p = g_open_paths[0];
    const char *utf = p.UTF8String;
    uint64_t len = utf ? (uint64_t)strlen(utf) : 0;
    if (len >= cap) len = cap - 1;
    if (len > 0) memcpy(buf, utf, (size_t)len);
    buf[len] = '\0';
    [g_open_paths removeObjectAtIndex:0];
    pthread_mutex_unlock(&g_open_mu);
    return len;
}

uint64_t sm_vis_drop_count(void) {
    pthread_mutex_lock(&g_open_mu);
    uint64_t n = g_vis_drop_paths ? (uint64_t)g_vis_drop_paths.count : 0;
    pthread_mutex_unlock(&g_open_mu);
    return n;
}

uint64_t sm_vis_drop_pop(char *buf, uint64_t cap) {
    if (buf == NULL || cap == 0) return 0;
    pthread_mutex_lock(&g_open_mu);
    if (g_vis_drop_paths == nil || g_vis_drop_paths.count == 0) {
        pthread_mutex_unlock(&g_open_mu);
        buf[0] = '\0';
        return 0;
    }
    NSString *p = g_vis_drop_paths[0];
    const char *utf = p.UTF8String;
    uint64_t len = utf ? (uint64_t)strlen(utf) : 0;
    if (len >= cap) len = cap - 1;
    if (len > 0) memcpy(buf, utf, (size_t)len);
    buf[len] = '\0';
    [g_vis_drop_paths removeObjectAtIndex:0];
    pthread_mutex_unlock(&g_open_mu);
    return len;
}

uint64_t sm_dnd_test_vis_pasteboard_count(NSPasteboard *pb) {
    return sm_enqueue_vis_pasteboard_files(pb);
}
