#import <Cocoa/Cocoa.h>
#import "MCSettings.h"

NS_ASSUME_NONNULL_BEGIN

extern const CGFloat kMCPadH;
extern const CGFloat kMCPadTop;
extern const CGFloat kMCPadBottom;

typedef NSMenu * _Nullable (^MCMenuProvider)(void);

@interface MCClockContainerView : NSView

@property (nonatomic, copy, nullable) MCMenuProvider menuProvider;

+ (NSSize)visualSizeForSize:(MCClockSize)size showSeconds:(BOOL)showSeconds;
+ (NSSize)windowSizeForSize:(MCClockSize)size showSeconds:(BOOL)showSeconds;

- (void)applySize:(MCClockSize)size isBold:(BOOL)isBold showSeconds:(BOOL)showSeconds;
- (void)updateHour:(NSString *)hour minute:(NSString *)minute;
- (void)updateSecond:(NSString *)second;

@end

NS_ASSUME_NONNULL_END
