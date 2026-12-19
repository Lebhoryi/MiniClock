#import "MCClockView.h"
#import <CoreText/CoreText.h>
#import <math.h>

const CGFloat kMCPadH = 10.0;
const CGFloat kMCPadTop = 8.0;
const CGFloat kMCPadBottom = 12.0;

static const CGFloat kMCSecPadLeft = 4.0;
static const CGFloat kMCSecPadRight = 4.0;
static const CGFloat kMCSecPadBottom = 5.0;
static const CGFloat kMCSecPadTop = 4.0;

static inline CGFloat MCSnapToPixel(CGFloat value, CGFloat scale) {
    return round(value * scale) / scale;
}

static CTLineRef MCCreateLine(NSString *text, NSFont *font) {
    NSDictionary<NSAttributedStringKey, id> *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor whiteColor]
    };
    NSAttributedString *attrStr = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attrStr);
}

#pragma mark - MCClockTilesView

@interface MCClockTilesView : NSView
@property (nonatomic, copy, nullable) MCMenuProvider menuProvider;
- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold;
- (void)updateHour:(NSString *)hour minute:(NSString *)minute;
@end

@implementation MCClockTilesView {
    MCClockSize _clockSize;
    BOOL _isBold;
    BOOL _hasConfig;

    NSString *_hourText;
    NSString *_minuteText;

    NSFont *_mainFont;
    CTLineRef _hourLine;
    CGFloat _hourWidth;
    CTLineRef _minuteLine;
    CGFloat _minuteWidth;

    CGImageRef _cachedCardBg;
    NSSize _cachedBgBoundsSize;
    CGFloat _cachedBgScale;
    MCClockSize _cachedBgClockSize;
    BOOL _hasBgCache;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _hourText = @"00";
        _minuteText = @"00";
    }
    return self;
}

- (void)dealloc {
    if (_hourLine) CFRelease(_hourLine);
    if (_minuteLine) CFRelease(_minuteLine);
    if (_cachedCardBg) CFRelease(_cachedCardBg);
}

- (BOOL)isOpaque {
    return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    return self.menuProvider ? self.menuProvider() : nil;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self invalidateBackgroundCache];
    self.needsDisplay = YES;
}

- (void)invalidateBackgroundCache {
    if (_cachedCardBg) {
        CFRelease(_cachedCardBg);
        _cachedCardBg = NULL;
    }
    _hasBgCache = NO;
}

- (void)rebuildLines {
    if (!_mainFont) return;
    if (_hourLine) CFRelease(_hourLine);
    if (_minuteLine) CFRelease(_minuteLine);
    _hourLine = MCCreateLine(_hourText ?: @"00", _mainFont);
    _hourWidth = (CGFloat)CTLineGetTypographicBounds(_hourLine, NULL, NULL, NULL);
    _minuteLine = MCCreateLine(_minuteText ?: @"00", _mainFont);
    _minuteWidth = (CGFloat)CTLineGetTypographicBounds(_minuteLine, NULL, NULL, NULL);
}

- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold {
    BOOL configChanged = (!_hasConfig || _clockSize != size || _isBold != isBold);
    _hasConfig = YES;
    if (!configChanged) return;

    BOOL sizeChanged = (_clockSize != size || !_hasBgCache);
    _clockSize = size;
    _isBold = isBold;

    MCClockMetrics m = MCGetClockMetrics(size);
    _mainFont = [NSFont monospacedDigitSystemFontOfSize:m.fontSize
                                                weight:(isBold ? NSFontWeightBold : NSFontWeightRegular)];
    if (sizeChanged) {
        [self invalidateBackgroundCache];
    }
    [self rebuildLines];
    self.needsDisplay = YES;
}

- (void)updateHour:(NSString *)hour minute:(NSString *)minute {
    BOOL changed = NO;
    if (![_hourText isEqualToString:hour]) {
        _hourText = [hour copy];
        if (_mainFont) {
            if (_hourLine) CFRelease(_hourLine);
            _hourLine = MCCreateLine(_hourText, _mainFont);
            _hourWidth = (CGFloat)CTLineGetTypographicBounds(_hourLine, NULL, NULL, NULL);
        }
        changed = YES;
    }
    if (![_minuteText isEqualToString:minute]) {
        _minuteText = [minute copy];
        if (_mainFont) {
            if (_minuteLine) CFRelease(_minuteLine);
            _minuteLine = MCCreateLine(_minuteText, _mainFont);
            _minuteWidth = (CGFloat)CTLineGetTypographicBounds(_minuteLine, NULL, NULL, NULL);
        }
        changed = YES;
    }
    if (changed) {
        self.needsDisplay = YES;
    }
}

- (CGImageRef)ensureBackgroundImageWithScale:(CGFloat)scale {
    if (_hasBgCache &&
        _cachedCardBg != NULL &&
        NSEqualSizes(_cachedBgBoundsSize, self.bounds.size) &&
        _cachedBgScale == scale &&
        _cachedBgClockSize == _clockSize) {
        return _cachedCardBg;
    }

    [self invalidateBackgroundCache];

    size_t pixelW = (size_t)MAX(1.0, round(self.bounds.size.width * scale));
    size_t pixelH = (size_t)MAX(1.0, round(self.bounds.size.height * scale));
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) return NULL;

    CGContextRef bgCtx = CGBitmapContextCreate(NULL, pixelW, pixelH, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!bgCtx) return NULL;

    CGContextScaleCTM(bgCtx, scale, scale);
    NSGraphicsContext *nsBgCtx = [NSGraphicsContext graphicsContextWithCGContext:bgCtx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:nsBgCtx];

    MCClockMetrics m = MCGetClockMetrics(_clockSize);
    NSColor *tileColor = [NSColor colorWithSRGBRed:0.04 green:0.04 blue:0.04 alpha:1.0];
    NSColor *upperTileColor = [NSColor colorWithSRGBRed:0.085 green:0.085 blue:0.085 alpha:1.0];
    NSColor *borderColor = [NSColor colorWithWhite:1.0 alpha:0.12];
    NSColor *shadowColor = [NSColor colorWithWhite:0.0 alpha:0.35];

    for (NSInteger index = 0; index < 2; index++) {
        NSRect tileRect = NSMakeRect(kMCPadH + (CGFloat)index * (m.tileWidth + m.tileGap),
                                     kMCPadBottom,
                                     m.tileWidth,
                                     m.tileHeight);
        NSBezierPath *tilePath = [NSBezierPath bezierPathWithRoundedRect:tileRect
                                                                 xRadius:m.cornerRadius
                                                                 yRadius:m.cornerRadius];

        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = shadowColor;
        shadow.shadowOffset = NSMakeSize(0.0, -2.0);
        shadow.shadowBlurRadius = m.shadowBlur;
        [shadow set];
        [tileColor setFill];
        [tilePath fill];
        [NSGraphicsContext restoreGraphicsState];

        CGContextSaveGState(bgCtx);
        [tilePath addClip];
        [upperTileColor setFill];
        [NSBezierPath fillRect:NSMakeRect(tileRect.origin.x, NSMidY(tileRect), tileRect.size.width, tileRect.size.height / 2.0)];
        [tileColor setFill];
        [NSBezierPath fillRect:NSMakeRect(tileRect.origin.x, tileRect.origin.y, tileRect.size.width, tileRect.size.height / 2.0)];
        CGContextRestoreGState(bgCtx);

        NSRect borderRect = NSInsetRect(tileRect, 0.5, 0.5);
        CGFloat borderRadius = MAX(0.0, m.cornerRadius - 0.5);
        NSBezierPath *borderPath = [NSBezierPath bezierPathWithRoundedRect:borderRect
                                                                   xRadius:borderRadius
                                                                   yRadius:borderRadius];
        borderPath.lineWidth = 1.0;
        [borderColor setStroke];
        [borderPath stroke];
    }

    [NSGraphicsContext restoreGraphicsState];

    _cachedCardBg = CGBitmapContextCreateImage(bgCtx);
    CGContextRelease(bgCtx);
    _cachedBgBoundsSize = self.bounds.size;
    _cachedBgScale = scale;
    _cachedBgClockSize = _clockSize;
    _hasBgCache = (_cachedCardBg != NULL);
    return _cachedCardBg;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSGraphicsContext *nsCtx = [NSGraphicsContext currentContext];
    if (!nsCtx || !_mainFont) return;
    CGContextRef ctx = nsCtx.CGContext;
    CGContextClearRect(ctx, self.bounds);

    CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
    if (scale <= 0.0) scale = 2.0;

    CGImageRef bgImage = [self ensureBackgroundImageWithScale:scale];
    if (bgImage) {
        CGContextDrawImage(ctx, self.bounds, bgImage);
    }

    MCClockMetrics m = MCGetClockMetrics(_clockSize);
    CTLineRef lines[2] = { _hourLine, _minuteLine };
    CGFloat widths[2] = { _hourWidth, _minuteWidth };

    for (NSInteger index = 0; index < 2; index++) {
        NSRect tileRect = NSMakeRect(kMCPadH + (CGFloat)index * (m.tileWidth + m.tileGap),
                                     kMCPadBottom,
                                     m.tileWidth,
                                     m.tileHeight);
        if (lines[index]) {
            CGFloat textX = tileRect.origin.x + (tileRect.size.width - widths[index]) / 2.0;
            CGFloat textY = tileRect.origin.y + (tileRect.size.height - _mainFont.capHeight) / 2.0;

            CGContextSaveGState(ctx);
            CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
            CGContextSetTextPosition(ctx, textX, textY);
            CTLineDraw(lines[index], ctx);
            CGContextRestoreGState(ctx);
        }

        CGFloat lineY = MCSnapToPixel(NSMidY(tileRect) - m.dividerThickness / 2.0, scale);
        CGRect lineRect = CGRectMake(tileRect.origin.x + 1.0,
                                     lineY,
                                     tileRect.size.width - 2.0,
                                     m.dividerThickness);
        CGContextSetRGBFillColor(ctx, 0.0, 0.0, 0.0, 1.0);
        CGContextFillRect(ctx, lineRect);

        CGRect hairlineRect = CGRectMake(tileRect.origin.x + 1.0,
                                         MCSnapToPixel(lineRect.origin.y - 0.5, scale),
                                         tileRect.size.width - 2.0,
                                         0.5);
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.05);
        CGContextFillRect(ctx, hairlineRect);
    }
}

@end

#pragma mark - MCClockSecondsView

@interface MCClockSecondsView : NSView
@property (nonatomic, copy, nullable) MCMenuProvider menuProvider;
- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold;
- (void)updateSecond:(NSString *)second;
- (CGFloat)capHeight;
@end

@implementation MCClockSecondsView {
    MCClockSize _clockSize;
    BOOL _isBold;
    BOOL _hasConfig;

    NSString *_secondText;
    NSFont *_secFont;
    CTLineRef _secondLine;

    CGColorRef _haloColor;
    CGColorRef _dropColor;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _secondText = @"00";
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        if (cs) {
            const CGFloat haloComps[2] = { 0.0, 0.65 };
            const CGFloat dropComps[2] = { 0.0, 0.50 };
            _haloColor = CGColorCreate(cs, haloComps);
            _dropColor = CGColorCreate(cs, dropComps);
            CGColorSpaceRelease(cs);
        }
    }
    return self;
}

- (void)dealloc {
    if (_secondLine) CFRelease(_secondLine);
    if (_haloColor) CFRelease(_haloColor);
    if (_dropColor) CFRelease(_dropColor);
}

- (BOOL)isOpaque {
    return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    return self.menuProvider ? self.menuProvider() : nil;
}

- (CGFloat)capHeight {
    return _secFont ? _secFont.capHeight : 0.0;
}

- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold {
    BOOL configChanged = (!_hasConfig || _clockSize != size || _isBold != isBold);
    _hasConfig = YES;
    if (!configChanged) return;

    _clockSize = size;
    _isBold = isBold;

    MCClockMetrics m = MCGetClockMetrics(size);
    _secFont = [NSFont monospacedDigitSystemFontOfSize:m.secondsFontSize
                                               weight:(isBold ? NSFontWeightBold : NSFontWeightMedium)];
    if (_secondLine) CFRelease(_secondLine);
    _secondLine = MCCreateLine(_secondText ?: @"00", _secFont);
    self.needsDisplay = YES;
}

- (void)updateSecond:(NSString *)second {
    if ([_secondText isEqualToString:second]) return;
    _secondText = [second copy];
    if (_secFont) {
        if (_secondLine) CFRelease(_secondLine);
        _secondLine = MCCreateLine(_secondText, _secFont);
    }
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSGraphicsContext *nsCtx = [NSGraphicsContext currentContext];
    if (!nsCtx || !_secondLine) return;
    CGContextRef ctx = nsCtx.CGContext;
    CGContextClearRect(ctx, self.bounds);

    CGPoint textPos = CGPointMake(kMCSecPadLeft, kMCSecPadBottom);

    CGContextSaveGState(ctx);
    CGContextSetShadowWithColor(ctx, CGSizeZero, 2.0, _haloColor);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx, textPos.x, textPos.y);
    CTLineDraw(_secondLine, ctx);
    CGContextRestoreGState(ctx);

    CGContextSaveGState(ctx);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, -1.0), 3.5, _dropColor);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx, textPos.x, textPos.y);
    CTLineDraw(_secondLine, ctx);
    CGContextRestoreGState(ctx);
}

@end

#pragma mark - MCClockContainerView

@implementation MCClockContainerView {
    MCClockTilesView *_tilesView;
    MCClockSecondsView *_secondsView;
}

+ (NSSize)visualSizeForSize:(MCClockSize)size showSeconds:(BOOL)showSeconds {
    MCClockMetrics m = MCGetClockMetrics(size);
    CGFloat baseWidth = 2.0 * m.tileWidth + m.tileGap;
    CGFloat width = showSeconds ? (baseWidth + m.secondsGap + m.secondsAreaWidth) : baseWidth;
    return NSMakeSize(width, m.tileHeight);
}

+ (NSSize)windowSizeForSize:(MCClockSize)size showSeconds:(BOOL)showSeconds {
    NSSize visual = [self visualSizeForSize:size showSeconds:showSeconds];
    return NSMakeSize(visual.width + kMCPadH * 2.0, visual.height + kMCPadTop + kMCPadBottom);
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _tilesView = [[MCClockTilesView alloc] initWithFrame:NSZeroRect];
        _secondsView = [[MCClockSecondsView alloc] initWithFrame:NSZeroRect];
        [self addSubview:_tilesView];
        [self addSubview:_secondsView];
    }
    return self;
}

- (void)setMenuProvider:(MCMenuProvider)menuProvider {
    _menuProvider = [menuProvider copy];
    _tilesView.menuProvider = _menuProvider;
    _secondsView.menuProvider = _menuProvider;
}

- (BOOL)isOpaque {
    return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    return self.menuProvider ? self.menuProvider() : nil;
}

- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold showSeconds:(BOOL)showSeconds {
    MCClockMetrics m = MCGetClockMetrics(size);
    NSSize baseWinSize = [MCClockContainerView windowSizeForSize:size showSeconds:NO];
    _tilesView.frame = NSMakeRect(0.0, 0.0, baseWinSize.width, baseWinSize.height);
    [_tilesView applySize:size isBold:isBold];

    [_secondsView applySize:size isBold:isBold];
    CGFloat secX = kMCPadH + 2.0 * m.tileWidth + m.tileGap + m.secondsGap;
    CGFloat secCapH = [_secondsView capHeight];
    CGFloat secY = kMCPadBottom + m.tileHeight - m.secondsTopOffset - secCapH;
    _secondsView.frame = NSMakeRect(secX - kMCSecPadLeft,
                                    secY - kMCSecPadBottom,
                                    m.secondsAreaWidth + kMCSecPadLeft + kMCSecPadRight,
                                    ceil(secCapH) + kMCSecPadBottom + kMCSecPadTop);
    _secondsView.hidden = !showSeconds;
}

- (void)updateHour:(NSString *)hour minute:(NSString *)minute {
    [_tilesView updateHour:hour minute:minute];
}

- (void)updateSecond:(NSString *)second {
    [_secondsView updateSecond:second];
}

@end
