#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin bridge that hosts the UTM-built QEMU (aarch64 system emulator) inside
/// this app process, using only its exported entry points:
///   qemu_init(argc, argv, envp) -> int
///   qemu_main_loop(void)
///   qemu_cleanup(void)
@interface MSTQemu : NSObject

/// True when this process may create executable memory (JIT). If false the
/// engine can only run with split-wx enabled, which is dramatically slower.
+ (BOOL)jitAvailable;

+ (BOOL)engineExists;

/// Starts the emulator on a dedicated high-priority thread. The completion
/// block is called on that thread; `error` is nil when the engine loaded fine.
/// This call returns immediately.
+ (BOOL)startWithArguments:(NSArray<NSString *> *)arguments
                completion:(void (^_Nullable)(NSString *_Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
