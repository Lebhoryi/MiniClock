#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MCClockSize) {
    MCClockSizeSmall = 0,
    MCClockSizeMedium = 1,
    MCClockSizeLarge = 2,
    MCClockSizeExtraLarge = 3
};

typedef struct {
    CGFloat fontSize;
    CGFloat tileWidth;
    CGFloat tileHeight;
    CGFloat cornerRadius;
    CGFloat tileGap;
    CGFloat shadowBlur;
    CGFloat secondsFontSize;
    CGFloat secondsGap;
    CGFloat secondsAreaWidth;
    CGFloat secondsTopOffset;
    CGFloat dividerThickness;
} MCClockMetrics;

MCClockMetrics MCGetClockMetrics(MCClockSize size);
NSString *MCClockSizeTitle(MCClockSize size);
NSString *MCClockSizeKey(MCClockSize size);
MCClockSize MCClockSizeFromKey(NSString * _Nullable key);

@interface MCClockSettings : NSObject

@property (nonatomic) BOOL showSeconds;
@property (nonatomic) BOOL isBold;
@property (nonatomic) MCClockSize size;
@property (nonatomic) BOOL isAnchoredTopRight;
@property (nonatomic, readonly) BOOL hasCustomTopRight;
@property (nonatomic) CGPoint customTopRight;

- (void)clearCustomTopRight;

@end

NS_ASSUME_NONNULL_END
