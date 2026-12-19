#import "MCClockPanel.h"

@implementation MCClockPanel

- (instancetype)initWithContentRect:(NSRect)contentRect {
    self = [super initWithContentRect:contentRect
                            styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [NSColor clearColor];
        self.hasShadow = NO;
        self.level = NSStatusWindowLevel;
        self.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                   NSWindowCollectionBehaviorFullScreenAuxiliary |
                                   NSWindowCollectionBehaviorStationary |
                                   NSWindowCollectionBehaviorIgnoresCycle);
        self.hidesOnDeactivate = NO;
        self.movableByWindowBackground = YES;
        self.releasedWhenClosed = NO;
        self.ignoresMouseEvents = NO;
        self.restorable = NO;
        self.animationBehavior = NSWindowAnimationBehaviorNone;
    }
    return self;
}

- (BOOL)canBecomeKeyWindow {
    return NO;
}

- (BOOL)canBecomeMainWindow {
    return NO;
}

@end
