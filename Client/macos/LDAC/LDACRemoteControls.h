#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Bridges AVRCP button presses and absolute volume between A2DPSource and macOS
// while LDAC playback is active (main queue).
@interface LDACRemoteControls : NSObject

@property (nonatomic, copy, nullable) BOOL (^sendVolumeHandler)(int volume);

- (void)handleOperation:(uint8_t)operation;
- (void)remoteVolumeChanged:(int)volume;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
