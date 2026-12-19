#import "MCAppDelegate.h"
#import "MCClockPanel.h"
#import "MCClockView.h"
#import "MCSettings.h"
#import <sys/time.h>
#import <time.h>

static const CGFloat kMCMarginRight = 16.0;
static const CGFloat kMCMarginTop = 12.0;

static NSString *MCTwoDigit(int value) {
    static NSString *table[60];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        for (int i = 0; i < 60; i++) {
            table[i] = [NSString stringWithFormat:@"%02d", i];
        }
    });
    if (value < 0) value = 0;
    if (value > 59) value = 59;
    return table[value];
}

typedef struct {
    int hour;
    int minute;
    int second;
    double frac;
} MCLocalTime;

static inline MCLocalTime MCGetLocalTime(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    time_t t = tv.tv_sec;
    struct tm tmBuf;
    localtime_r(&t, &tmBuf);
    int h = tmBuf.tm_hour;
    int m = tmBuf.tm_min;
    int s = tmBuf.tm_sec;
    if (h < 0) h = 0; else if (h > 23) h = 23;
    if (m < 0) m = 0; else if (m > 59) m = 59;
    if (s < 0) s = 0; else if (s > 59) s = 59;
    return (MCLocalTime){ h, m, s, (double)tv.tv_usec / 1000000.0 };
}

@implementation MCAppDelegate {
    MCClockSettings *_settings;
    MCClockPanel *_panel;
    MCClockContainerView *_clockView;
    dispatch_source_t _timer;

    BOOL _isProgrammaticMove;
    BOOL _systemSleeping;
    BOOL _screenSleeping;

    NSString *_lastHour;
    NSString *_lastMinute;
    NSString *_lastSecond;

    dispatch_block_t _pendingPositionSave;
    BOOL _hasPendingTopRight;
    CGPoint _pendingTopRight;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    _settings = [[MCClockSettings alloc] init];

    __weak typeof(self) weakSelf = self;
    NSSize initialSize = [MCClockContainerView windowSizeForSize:_settings.size showSeconds:_settings.showSeconds];
    _clockView = [[MCClockContainerView alloc] initWithFrame:NSMakeRect(0, 0, initialSize.width, initialSize.height)];
    _clockView.menuProvider = ^NSMenu * {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        return strongSelf ? [strongSelf buildContextMenu] : [[NSMenu alloc] init];
    };
    [_clockView applySize:_settings.size isBold:_settings.isBold showSeconds:_settings.showSeconds];

    _panel = [[MCClockPanel alloc] initWithContentRect:NSMakeRect(0, 0, initialSize.width, initialSize.height)];
    _panel.contentView = _clockView;
    _panel.delegate = self;

    [self applyInitialPosition];
    [self updateDisplayedTimeForce:YES];
    [_panel orderFrontRegardless];
    [self startTimer];

    NSNotificationCenter *wsnc = [NSWorkspace sharedWorkspace].notificationCenter;
    [wsnc addObserver:self selector:@selector(handleSystemWillSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [wsnc addObserver:self selector:@selector(handleSystemDidWake:) name:NSWorkspaceDidWakeNotification object:nil];
    [wsnc addObserver:self selector:@selector(handleScreensDidSleep:) name:NSWorkspaceScreensDidSleepNotification object:nil];
    [wsnc addObserver:self selector:@selector(handleScreensDidWake:) name:NSWorkspaceScreensDidWakeNotification object:nil];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(handleClockOrTimeZoneChange:) name:NSSystemClockDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(handleClockOrTimeZoneChange:) name:NSSystemTimeZoneDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(handleClockOrTimeZoneChange:) name:NSCalendarDayChangedNotification object:nil];
    [nc addObserver:self selector:@selector(handleScreenParametersChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self flushPendingPositionSave];
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Positioning & Layout

- (NSScreen *)primaryScreen {
    return NSScreen.screens.firstObject ?: NSScreen.mainScreen;
}

- (NSScreen *)screenContainingPoint:(CGPoint)point {
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(point, screen.frame)) {
            return screen;
        }
    }
    return [self primaryScreen];
}

- (CGPoint)currentVisualTopRight {
    NSRect frame = _panel.frame;
    return CGPointMake(NSMaxX(frame) - kMCPadH, NSMaxY(frame) - kMCPadTop);
}

- (void)setPanelFrameWithTargetRight:(CGFloat)targetRight
                           targetTop:(CGFloat)targetTop
                          visualSize:(NSSize)visualSize
                          windowSize:(NSSize)windowSize
                             clampIn:(NSRect)visibleFrame {
    CGFloat originX = targetRight - visualSize.width - kMCPadH;
    CGFloat originY = targetTop - visualSize.height - kMCPadBottom;

    CGFloat minOriginX = NSMinX(visibleFrame) - kMCPadH;
    CGFloat maxOriginX = NSMaxX(visibleFrame) - visualSize.width - kMCPadH;
    CGFloat minOriginY = NSMinY(visibleFrame) - kMCPadBottom;
    CGFloat maxOriginY = NSMaxY(visibleFrame) - visualSize.height - kMCPadBottom;

    if (minOriginX <= maxOriginX) {
        originX = MIN(MAX(originX, minOriginX), maxOriginX);
    }
    if (minOriginY <= maxOriginY) {
        originY = MIN(MAX(originY, minOriginY), maxOriginY);
    }

    _isProgrammaticMove = YES;
    [_panel setFrame:NSMakeRect(originX, originY, windowSize.width, windowSize.height) display:YES];
    _isProgrammaticMove = NO;
}

- (void)applyInitialPosition {
    NSSize winSize = [MCClockContainerView windowSizeForSize:_settings.size showSeconds:_settings.showSeconds];
    NSSize visualSize = [MCClockContainerView visualSizeForSize:_settings.size showSeconds:_settings.showSeconds];

    if (_settings.isAnchoredTopRight || !_settings.hasCustomTopRight) {
        NSScreen *screen = [self primaryScreen];
        if (!screen) return;
        NSRect vf = screen.visibleFrame;
        [self setPanelFrameWithTargetRight:NSMaxX(vf) - kMCMarginRight
                                 targetTop:NSMaxY(vf) - kMCMarginTop
                                visualSize:visualSize
                                windowSize:winSize
                                   clampIn:vf];
    } else {
        CGPoint saved = _settings.customTopRight;
        NSScreen *screen = [self screenContainingPoint:saved];
        if (!screen) return;
        [self setPanelFrameWithTargetRight:saved.x
                                 targetTop:saved.y
                                visualSize:visualSize
                                windowSize:winSize
                                   clampIn:screen.visibleFrame];
    }
}

- (void)applyLayoutKeepVisualTopRight:(BOOL)keepTopRight {
    NSScreen *targetScreen = nil;
    CGFloat targetRight = 0.0;
    CGFloat targetTop = 0.0;

    if (_settings.isAnchoredTopRight || !keepTopRight) {
        targetScreen = [self primaryScreen];
        if (!targetScreen) return;
        NSRect vf = targetScreen.visibleFrame;
        targetRight = NSMaxX(vf) - kMCMarginRight;
        targetTop = NSMaxY(vf) - kMCMarginTop;
    } else {
        CGPoint currentTR = [self currentVisualTopRight];
        targetScreen = [self screenContainingPoint:currentTR];
        targetRight = currentTR.x;
        targetTop = currentTR.y;
    }

    NSSize winSize = [MCClockContainerView windowSizeForSize:_settings.size showSeconds:_settings.showSeconds];
    NSSize visualSize = [MCClockContainerView visualSizeForSize:_settings.size showSeconds:_settings.showSeconds];

    [_clockView applySize:_settings.size isBold:_settings.isBold showSeconds:_settings.showSeconds];

    if (targetScreen) {
        [self setPanelFrameWithTargetRight:targetRight
                                 targetTop:targetTop
                                visualSize:visualSize
                                windowSize:winSize
                                   clampIn:targetScreen.visibleFrame];
    } else {
        CGFloat originX = targetRight - visualSize.width - kMCPadH;
        CGFloat originY = targetTop - visualSize.height - kMCPadBottom;
        _isProgrammaticMove = YES;
        [_panel setFrame:NSMakeRect(originX, originY, winSize.width, winSize.height) display:YES];
        _isProgrammaticMove = NO;
    }
}

- (void)windowDidMove:(NSNotification *)notification {
    (void)notification;
    if (_isProgrammaticMove) return;

    _pendingTopRight = [self currentVisualTopRight];
    _hasPendingTopRight = YES;

    if (_pendingPositionSave) {
        dispatch_block_cancel(_pendingPositionSave);
    }

    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            [strongSelf flushPendingPositionSave];
        }
    });
    _pendingPositionSave = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

- (void)flushPendingPositionSave {
    if (_pendingPositionSave) {
        dispatch_block_cancel(_pendingPositionSave);
        _pendingPositionSave = nil;
    }
    if (!_hasPendingTopRight) return;
    _hasPendingTopRight = NO;
    _settings.isAnchoredTopRight = NO;
    _settings.customTopRight = _pendingTopRight;
}

#pragma mark - Time Updates & Sleep-Aware Persistent Timer

- (void)updateDisplayedTimeForce:(BOOL)force {
    MCLocalTime now = MCGetLocalTime();
    NSString *h = MCTwoDigit(now.hour);
    NSString *m = MCTwoDigit(now.minute);
    NSString *s = MCTwoDigit(now.second);

    BOOL hmChanged = force || ![_lastHour isEqualToString:h] || ![_lastMinute isEqualToString:m];
    if (hmChanged) {
        _lastHour = h;
        _lastMinute = m;
        [_clockView updateHour:h minute:m];
    }

    BOOL secChanged = force || ![_lastSecond isEqualToString:s];
    if (secChanged) {
        _lastSecond = s;
        if (_settings.showSeconds || force) {
            [_clockView updateSecond:s];
        }
    }
}

- (void)startTimer {
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf updateDisplayedTimeForce:NO];
        [strongSelf scheduleNextTick];
    });
    [self scheduleNextTick];
    dispatch_resume(_timer);
}

- (void)disarmTimer {
    if (!_timer) return;
    dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
}

- (void)scheduleNextTick {
    if (!_timer) return;
    if (_systemSleeping || _screenSleeping) {
        [self disarmTimer];
        return;
    }

    MCLocalTime now = MCGetLocalTime();
    double delay;
    uint64_t leewayNs;

    if (_settings.showSeconds) {
        delay = 1.0 - now.frac + 0.005;
        if (delay < 0.02) delay = 0.02;
        leewayNs = 15ULL * NSEC_PER_MSEC;
    } else {
        delay = 60.0 - (double)now.second - now.frac + 0.005;
        if (delay < 0.05) delay = 0.05;
        leewayNs = 100ULL * NSEC_PER_MSEC;
    }

    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * (double)NSEC_PER_SEC));
    dispatch_source_set_timer(_timer, deadline, DISPATCH_TIME_FOREVER, leewayNs);
}

- (void)refreshTimeAndReschedule {
    [self updateDisplayedTimeForce:YES];
    [self scheduleNextTick];
}

#pragma mark - Notifications

- (void)handleSystemWillSleep:(NSNotification *)notification {
    (void)notification;
    _systemSleeping = YES;
    [self disarmTimer];
}

- (void)handleSystemDidWake:(NSNotification *)notification {
    (void)notification;
    _systemSleeping = NO;
    tzset();
    if (!_screenSleeping) {
        [self refreshTimeAndReschedule];
    }
}

- (void)handleScreensDidSleep:(NSNotification *)notification {
    (void)notification;
    _screenSleeping = YES;
    [self disarmTimer];
}

- (void)handleScreensDidWake:(NSNotification *)notification {
    (void)notification;
    _screenSleeping = NO;
    tzset();
    if (!_systemSleeping) {
        [self refreshTimeAndReschedule];
    }
}

- (void)handleClockOrTimeZoneChange:(NSNotification *)notification {
    (void)notification;
    tzset();
    [self refreshTimeAndReschedule];
}

- (void)handleScreenParametersChanged:(NSNotification *)notification {
    (void)notification;
    [self applyLayoutKeepVisualTopRight:!_settings.isAnchoredTopRight];
}

#pragma mark - Context Menu

- (NSMenu *)buildContextMenu {
    NSMenu *menu = [[NSMenu alloc] init];

    NSMenuItem *secondsItem = [[NSMenuItem alloc] initWithTitle:@"显示秒数" action:@selector(toggleSeconds:) keyEquivalent:@""];
    secondsItem.target = self;
    secondsItem.state = _settings.showSeconds ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:secondsItem];

    NSMenuItem *boldItem = [[NSMenuItem alloc] initWithTitle:@"粗体数字" action:@selector(toggleBold:) keyEquivalent:@""];
    boldItem.target = self;
    boldItem.state = _settings.isBold ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:boldItem];

    NSMenu *sizeMenu = [[NSMenu alloc] init];
    for (NSInteger raw = MCClockSizeSmall; raw <= MCClockSizeExtraLarge; raw++) {
        MCClockSize size = (MCClockSize)raw;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:MCClockSizeTitle(size)
                                                      action:@selector(selectSize:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = raw;
        item.state = (_settings.size == size) ? NSControlStateValueOn : NSControlStateValueOff;
        [sizeMenu addItem:item];
    }
    NSMenuItem *sizeRootItem = [[NSMenuItem alloc] initWithTitle:@"尺寸" action:nil keyEquivalent:@""];
    sizeRootItem.submenu = sizeMenu;
    [menu addItem:sizeRootItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *resetItem = [[NSMenuItem alloc] initWithTitle:@"回到右上角" action:@selector(resetToTopRight:) keyEquivalent:@""];
    resetItem.target = self;
    [menu addItem:resetItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出 MiniClock" action:@selector(quitApp:) keyEquivalent:@""];
    quitItem.target = self;
    [menu addItem:quitItem];

    return menu;
}

- (void)toggleSeconds:(NSMenuItem *)sender {
    (void)sender;
    _settings.showSeconds = !_settings.showSeconds;
    [self applyLayoutKeepVisualTopRight:YES];
    [self refreshTimeAndReschedule];
}

- (void)toggleBold:(NSMenuItem *)sender {
    (void)sender;
    _settings.isBold = !_settings.isBold;
    [_clockView applySize:_settings.size isBold:_settings.isBold showSeconds:_settings.showSeconds];
}

- (void)selectSize:(NSMenuItem *)sender {
    if (sender.tag < MCClockSizeSmall || sender.tag > MCClockSizeExtraLarge) return;
    _settings.size = (MCClockSize)sender.tag;
    [self applyLayoutKeepVisualTopRight:YES];
}

- (void)resetToTopRight:(NSMenuItem *)sender {
    (void)sender;
    if (_pendingPositionSave) {
        dispatch_block_cancel(_pendingPositionSave);
        _pendingPositionSave = nil;
    }
    _hasPendingTopRight = NO;
    _settings.isAnchoredTopRight = YES;
    [_settings clearCustomTopRight];
    [self applyLayoutKeepVisualTopRight:NO];
}

- (void)quitApp:(NSMenuItem *)sender {
    (void)sender;
    [NSApp terminate:nil];
}

@end
