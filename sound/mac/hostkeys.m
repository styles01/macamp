#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#include <pthread.h>
#include <string.h>
#include <stdlib.h>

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
                // Remove from the live menu entirely so host menu-key sync cannot restore it
                // and performKeyEquivalent: falls through to Blood key handlers.
                [menu removeItem:item];
                cleared += 1;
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

void sm_host_install_open_handler(void) {
    pthread_mutex_lock(&g_open_mu);
    if (g_open_paths == nil) g_open_paths = [[NSMutableArray alloc] init];
    BOOL need = !g_open_installed;
    pthread_mutex_unlock(&g_open_mu);
    if (!need) return;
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
