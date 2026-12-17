#import "CrashLog.h"
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>
#import <stdio.h>
#include <stdlib.h>

/// Kept open for the whole process so a signal handler can write without allocating.
static int gCrashFD = -1;

static NSString *MSTCrashPath(void) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (docs.count == 0) { return nil; }
    return [docs.firstObject stringByAppendingPathComponent:@"crash.log"];
}

static void MSTAppendCrashText(NSString *text) {
    NSString *path = MSTCrashPath();
    if (!path) { return; }
    FILE *f = fopen(path.fileSystemRepresentation, "a");
    if (!f) { return; }
    NSString *stamp = [NSString stringWithFormat:@"\n=== %@ ===\n%@\n", [NSDate date], text];
    fputs(stamp.UTF8String, f);
    fclose(f);
}

static void MSTExceptionHandler(NSException *exception) {
    NSString *info = [NSString stringWithFormat:@"%@\n%@\n%@",
                      exception.name,
                      exception.reason,
                      [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    MSTAppendCrashText(info);
}

static const char *MSTSignalName(int sig) {
    switch (sig) {
        case SIGSEGV: return "SIGSEGV bad memory access";
        case SIGBUS:  return "SIGBUS bus error";
        case SIGILL:  return "SIGILL illegal instruction";
        case SIGABRT: return "SIGABRT abort";
        case SIGFPE:  return "SIGFPE arithmetic";
        case SIGTRAP: return "SIGTRAP trap";
        default:      return "unknown signal";
    }
}

static void MSTSignalHandler(int sig) {
    if (gCrashFD >= 0) {
        char buf[160];
        int n = snprintf(buf, sizeof(buf), "\n=== CRASH %d: %s ===\n", sig, MSTSignalName(sig));
        if (n > 0) { (void)write(gCrashFD, buf, (size_t)n); }
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

@implementation MSTCrashLog

+ (void)install {
    NSSetUncaughtExceptionHandler(&MSTExceptionHandler);

    NSString *path = MSTCrashPath();
    if (path) {
        gCrashFD = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
        if (gCrashFD >= 0) {
            const char *boot = "\n=== app launched ===\n";
            (void)write(gCrashFD, boot, strlen(boot));
        }
    }
    signal(SIGSEGV, MSTSignalHandler);
    signal(SIGBUS, MSTSignalHandler);
    signal(SIGILL, MSTSignalHandler);
    signal(SIGABRT, MSTSignalHandler);
    signal(SIGFPE, MSTSignalHandler);
    signal(SIGTRAP, MSTSignalHandler);
}

@end
