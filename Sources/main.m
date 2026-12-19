#import <Cocoa/Cocoa.h>
#import <unistd.h>
#import "MCAppDelegate.h"

int main(int argc, const char * argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"com.miniclock.app";
        pid_t selfPID = getpid();
        NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID];
        for (NSRunningApplication *app in running) {
            if (app.processIdentifier != selfPID) {
                return 0;
            }
        }

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        MCAppDelegate *delegate = [[MCAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
        (void)delegate;
    }
    return 0;
}
