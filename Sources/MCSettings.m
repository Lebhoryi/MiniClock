#import "MCSettings.h"

static NSString * const kKeyShowSeconds = @"MiniClock.showSeconds";
static NSString * const kKeyIsBold = @"MiniClock.isBold";
static NSString * const kKeySize = @"MiniClock.size";
static NSString * const kKeyAnchoredTopRight = @"MiniClock.isAnchoredTopRight";
static NSString * const kKeyCustomTopRightX = @"MiniClock.customTopRightX";
static NSString * const kKeyCustomTopRightY = @"MiniClock.customTopRightY";

MCClockMetrics MCGetClockMetrics(MCClockSize size) {
    switch (size) {
        case MCClockSizeSmall:
            return (MCClockMetrics){ 24, 46, 40, 8, 5, 4, 11, 4, 18, 2.5, 0.75 };
        case MCClockSizeMedium:
            return (MCClockMetrics){ 34, 64, 56, 10, 7, 6, 14, 5, 22, 3.5, 1.0 };
        case MCClockSizeLarge:
            return (MCClockMetrics){ 48, 90, 78, 13, 9, 7, 20, 6, 31, 5.0, 1.25 };
        case MCClockSizeExtraLarge:
            return (MCClockMetrics){ 68, 126, 110, 16, 12, 8, 28, 8, 44, 7.0, 1.75 };
    }
    return (MCClockMetrics){ 34, 64, 56, 10, 7, 6, 14, 5, 22, 3.5, 1.0 };
}

NSString *MCClockSizeTitle(MCClockSize size) {
    switch (size) {
        case MCClockSizeSmall: return @"小";
        case MCClockSizeMedium: return @"中";
        case MCClockSizeLarge: return @"大";
        case MCClockSizeExtraLarge: return @"特大";
    }
    return @"中";
}

NSString *MCClockSizeKey(MCClockSize size) {
    switch (size) {
        case MCClockSizeSmall: return @"small";
        case MCClockSizeMedium: return @"medium";
        case MCClockSizeLarge: return @"large";
        case MCClockSizeExtraLarge: return @"extraLarge";
    }
    return @"medium";
}

MCClockSize MCClockSizeFromKey(NSString * _Nullable key) {
    if ([key isEqualToString:@"small"]) return MCClockSizeSmall;
    if ([key isEqualToString:@"large"]) return MCClockSizeLarge;
    if ([key isEqualToString:@"extraLarge"]) return MCClockSizeExtraLarge;
    return MCClockSizeMedium;
}

@implementation MCClockSettings {
    NSUserDefaults *_defaults;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _defaults = [NSUserDefaults standardUserDefaults];
    }
    return self;
}

- (BOOL)showSeconds {
    id value = [_defaults objectForKey:kKeyShowSeconds];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

- (void)setShowSeconds:(BOOL)showSeconds {
    [_defaults setBool:showSeconds forKey:kKeyShowSeconds];
}

- (BOOL)isBold {
    id value = [_defaults objectForKey:kKeyIsBold];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

- (void)setIsBold:(BOOL)isBold {
    [_defaults setBool:isBold forKey:kKeyIsBold];
}

- (MCClockSize)size {
    return MCClockSizeFromKey([_defaults stringForKey:kKeySize]);
}

- (void)setSize:(MCClockSize)size {
    [_defaults setObject:MCClockSizeKey(size) forKey:kKeySize];
}

- (BOOL)isAnchoredTopRight {
    id value = [_defaults objectForKey:kKeyAnchoredTopRight];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : YES;
}

- (void)setIsAnchoredTopRight:(BOOL)isAnchoredTopRight {
    [_defaults setBool:isAnchoredTopRight forKey:kKeyAnchoredTopRight];
}

- (BOOL)hasCustomTopRight {
    return [_defaults objectForKey:kKeyCustomTopRightX] != nil &&
           [_defaults objectForKey:kKeyCustomTopRightY] != nil;
}

- (CGPoint)customTopRight {
    return CGPointMake([_defaults doubleForKey:kKeyCustomTopRightX],
                       [_defaults doubleForKey:kKeyCustomTopRightY]);
}

- (void)setCustomTopRight:(CGPoint)customTopRight {
    [_defaults setDouble:(double)customTopRight.x forKey:kKeyCustomTopRightX];
    [_defaults setDouble:(double)customTopRight.y forKey:kKeyCustomTopRightY];
}

- (void)clearCustomTopRight {
    [_defaults removeObjectForKey:kKeyCustomTopRightX];
    [_defaults removeObjectForKey:kKeyCustomTopRightY];
}

@end
