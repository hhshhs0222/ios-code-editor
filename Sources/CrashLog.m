#import "CrashLog.h"

static void MSTAppendCrashText(NSString *text) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (docs.count == 0) { return; }
    NSString *path = [docs.firstObject stringByAppendingPathComponent:@"crash.log"];
    NSString *stamp = [NSString stringWithFormat:@"\n=== %@ ===\n%@\n", [NSDate date], text];
    FILE *f = fopen(path.fileSystemRepresentation, "a");
    if (f) {
        fputs(stamp.UTF8String, f);
        fclose(f);
    }
}

static void MSTExceptionHandler(NSException *exception) {
    NSString *info = [NSString stringWithFormat:@"%@\n%@\n%@",
                      exception.name,
                      exception.reason,
                      [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    MSTAppendCrashText(info);
}

@implementation MSTCrashLog

+ (void)install {
    NSSetUncaughtExceptionHandler(&MSTExceptionHandler);
}

@end
