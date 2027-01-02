#import <AppKit/AppKit.h>
#include <stdbool.h>

static int clear_in_menu(NSMenu *menu, NSString *key) {
    int cleared = 0;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu != nil) {
            cleared += clear_in_menu(item.submenu, key);
        }
        NSString *eq = item.keyEquivalent;
        if (eq != nil && [eq isEqualToString:key]) {
            NSEventModifierFlags mods = item.keyEquivalentModifierMask;
            if ((mods & NSEventModifierFlagCommand) != 0) {
                item.keyEquivalent = @"";
                cleared += 1;
            }
        }
    }
    return cleared;
}

int sm_host_clear_menu_key(const char *key) {
    if (key == NULL || key[0] == '\0') return 0;
    NSApplication *app = NSApp;
    if (app == nil || app.mainMenu == nil) return 0;
    NSString *k = [NSString stringWithUTF8String:key];
    return clear_in_menu(app.mainMenu, k);
}
