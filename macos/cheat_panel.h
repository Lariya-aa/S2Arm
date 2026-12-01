#import <AppKit/AppKit.h>

@interface S2ACheatPanel : NSVisualEffectView
- (instancetype)initWithDirectory:(NSURL *)directory titleID:(uint64_t)titleID buildID:(NSString *)buildID close:(void (^)(void))close;
- (void)handleKeyDown:(NSEvent *)event;
- (void)navigateHeld:(NSInteger)direction atTime:(NSTimeInterval)now;
- (void)toggleSelection;
@end
