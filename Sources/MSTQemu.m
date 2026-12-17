#import "MSTQemu.h"
#import <dlfcn.h>
#import <pthread.h>
#import <unistd.h>
#import <sys/mman.h>
#import <sys/types.h>
#import <string.h>
#import <stdio.h>
#include <stdlib.h>

extern char **environ;
extern char ***_NSGetEnviron(void);

#ifndef SYS_csops
#define SYS_csops 169
#endif
#define MST_CS_OPS_STATUS 0
#define MST_CS_DEBUGGED   0x10000000

typedef int (*mst_qemu_init_t)(int, const char *[], const char *[]);
typedef void (*mst_qemu_main_loop_t)(void);
typedef void (*mst_qemu_cleanup_t)(void);

static void *gHandle = NULL;
static mst_qemu_init_t gInit = NULL;
static mst_qemu_main_loop_t gMainLoop = NULL;
static mst_qemu_cleanup_t gCleanup = NULL;

/// Appends one line to Documents/boot.log. Flushed every time so the last line
/// survives a hard crash in the engine thread.
static void MSTLog(NSString *line) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = docs.count ? docs.firstObject : NSTemporaryDirectory();
    NSString *path = [dir stringByAppendingPathComponent:@"boot.log"];
    FILE *f = fopen(path.fileSystemRepresentation, "a");
    if (!f) { return; }
    NSString *stamp = [NSString stringWithFormat:@"%.3f %@\n", [NSDate date].timeIntervalSince1970, line];
    fputs(stamp.UTF8String, f);
    fflush(f);
    fclose(f);
}

static NSString *MSTCodesignStatus(void) {
    int flags = 0;
    int rc = (int)syscall(SYS_csops, getpid(), MST_CS_OPS_STATUS, &flags, sizeof(flags));
    if (rc != 0) { return @"csops 不可用"; }
    return [NSString stringWithFormat:@"csops flags=0x%x debugged=%d jit=%d",
            flags,
            (flags & MST_CS_DEBUGGED) ? 1 : 0,
            (flags & MST_CS_DEBUGGED) ? 1 : 0];
}

@implementation MSTQemu

+ (NSString *)engineName { return @"qemu-aarch64-softmmu"; }

+ (NSString *)enginePath {
    NSString *bundle = [[NSBundle mainBundle] bundlePath];
    return [bundle stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Frameworks/%@.framework/%@", [self engineName], [self engineName]]];
}

+ (NSString *)frameworksDirectory {
    return [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"Frameworks"];
}

+ (BOOL)engineExists {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self enginePath]];
}

+ (BOOL)jitAvailable {
    const size_t sz = 64 * 1024;
    void *p = mmap(NULL, sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) { return NO; }
    int rc = mprotect(p, sz, PROT_READ | PROT_EXEC);
    munmap(p, sz);
    return rc == 0;
}

/// Loads every bundled framework individually so a missing dependency is named in
/// the log instead of turning into a dyld abort.
+ (void)preloadFrameworks {
    NSString *dir = [self frameworksDirectory];
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *n in items) {
        if ([n hasSuffix:@".framework"]) { [names addObject:n]; }
    }
    [names sortUsingSelector:@selector(compare:)];
    MSTLog([NSString stringWithFormat:@"preload: %lu frameworks", (unsigned long)names.count]);
    for (NSString *n in names) {
        NSString *base = [n stringByDeletingPathExtension];
        NSString *bin = [[dir stringByAppendingPathComponent:n] stringByAppendingPathComponent:base];
        if (![[NSFileManager defaultManager] fileExistsAtPath:bin]) {
            MSTLog([NSString stringWithFormat:@"preload SKIP %@", n]);
            continue;
        }
        void *h = dlopen(bin.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!h) {
            const char *e = dlerror();
            MSTLog([NSString stringWithFormat:@"preload FAIL %@: %s", n, e ? e : "?"]);
        } else {
            MSTLog([NSString stringWithFormat:@"preload ok   %@", n]);
        }
    }
}

typedef struct {
    int argc;
    char **argv;
    char **envp;
} mst_thread_ctx;

static char **mst_cstr_array(NSArray<NSString *> *items) {
    NSUInteger n = items.count;
    char **arr = (char **)calloc(n + 1, sizeof(char *));
    if (!arr) return NULL;
    for (NSUInteger i = 0; i < n; i++) {
        const char *s = [items[i] UTF8String];
        arr[i] = strdup(s ? s : "");
    }
    arr[n] = NULL;
    return arr;
}

static void mst_free_array(char **arr, NSUInteger n) {
    if (!arr) return;
    for (NSUInteger i = 0; i < n; i++) {
        if (arr[i]) free(arr[i]);
    }
    free(arr);
}

static void *mst_qemu_thread(void *raw) {
    mst_thread_ctx *ctx = (mst_thread_ctx *)raw;
    MSTLog(@"thread: entered");
    if (gInit) {
        MSTLog(@"thread: qemu_init begin");
        int ret = gInit(ctx->argc, (const char **)ctx->argv, (const char **)ctx->envp);
        MSTLog([NSString stringWithFormat:@"thread: qemu_init returned %d", ret]);
        if (ret == 0) {
            if (gMainLoop) {
                MSTLog(@"thread: main_loop begin");
                gMainLoop();
                MSTLog(@"thread: main_loop ended");
            }
            if (gCleanup) { gCleanup(); }
        }
    } else {
        MSTLog(@"thread: no qemu_init symbol");
    }
    free(ctx);
    return NULL;
}

+ (BOOL)startWithArguments:(NSArray<NSString *> *)arguments
                completion:(void (^_Nullable)(NSString *_Nullable))completion {
    MSTLog(@"=== start requested ===");
    MSTLog(MSTCodesignStatus());
    MSTLog([NSString stringWithFormat:@"engine: %@ exists=%d", [self enginePath], [self engineExists] ? 1 : 0]);

    if (!gHandle) {
        [self preloadFrameworks];
        NSString *path = [self enginePath];
        gHandle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!gHandle) {
            const char *err = dlerror();
            NSString *msg = [NSString stringWithFormat:@"dlopen 失败: %s", err ? err : "unknown"];
            MSTLog(msg);
            if (completion) { completion(msg); }
            return NO;
        }
        MSTLog(@"engine: dlopen ok");
        gInit = (mst_qemu_init_t)dlsym(gHandle, "qemu_init");
        gMainLoop = (mst_qemu_main_loop_t)dlsym(gHandle, "qemu_main_loop");
        gCleanup = (mst_qemu_cleanup_t)dlsym(gHandle, "qemu_cleanup");
        MSTLog([NSString stringWithFormat:@"engine: symbols init=%d loop=%d cleanup=%d",
                gInit != NULL, gMainLoop != NULL, gCleanup != NULL]);
        if (!gInit || !gMainLoop) {
            if (completion) { completion(@"引擎符号缺失：qemu_init / qemu_main_loop"); }
            dlclose(gHandle);
            gHandle = NULL;
            return NO;
        }
    }

    setenv("TMPDIR", NSTemporaryDirectory().fileSystemRepresentation, 1);
    setenv("HOME", NSHomeDirectory().fileSystemRepresentation, 1);

    NSString *tmp = NSTemporaryDirectory();
    NSMutableArray<NSString *> *full = [NSMutableArray arrayWithObject:@"qemu-system-aarch64"];
    [full addObjectsFromArray:arguments];
    [full addObjectsFromArray:@[@"-D", [tmp stringByAppendingPathComponent:@"qemu.log"]]];
    MSTLog([NSString stringWithFormat:@"argv: %@", [full componentsJoinedByString:@" "]]);

    mst_thread_ctx *ctx = (mst_thread_ctx *)calloc(1, sizeof(mst_thread_ctx));
    if (!ctx) {
        if (completion) { completion(@"内存不足"); }
        return NO;
    }
    ctx->argc = (int)full.count;
    ctx->argv = mst_cstr_array(full);
    ctx->envp = *_NSGetEnviron();

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);
    pthread_t tid;
    int rc = pthread_create(&tid, &attr, mst_qemu_thread, ctx);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        mst_free_array(ctx->argv, full.count);
        free(ctx);
        NSString *msg = [NSString stringWithFormat:@"pthread_create 失败: %d", rc];
        MSTLog(msg);
        if (completion) { completion(msg); }
        return NO;
    }
    pthread_detach(tid);
    MSTLog(@"thread: detached ok");
    if (completion) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            completion(nil);
        });
    }
    return YES;
}

@end
