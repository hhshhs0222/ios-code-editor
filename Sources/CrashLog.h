#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes uncaught exceptions to Documents/crash.log so a crash on device is readable.
@interface MSTCrashLog : NSObject
+ (void)install;
@end

NS_ASSUME_NONNULL_END
