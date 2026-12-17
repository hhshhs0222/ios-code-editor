#import "MSTQemu.h"
#import <dlfcn.h>
#import <pthread.h>
#import <unistd.h>
#import <sys/mman.h>
#import <sys/types.h>
#import <string.h>
#include <stdlib.h>

extern char **environ;

typedef int (*mst_qemu_init_t)(int, const char *[], const char *[]);
typedef void (*mst_qemu_main_loop_t)(void);
typedef void (*mst_qemu_cleanup_t)(void);

static void *gHandle = NULL;
static mst_qemu_init_t gInit = NULL;
static mst_qemu_main_loop_t gMainLoop = NULL;
static mst_qemu_cleanup_t gCleanup = NULL;

@implementation MSTQemu

+ (NSString *)enginePath {
    NSString *bundle = [[NSBundle mainBundle] bundlePath];
    return [bundle stringByAppendingPathComponent:@"Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu"];
}

+ (BOOL)engineExists {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self enginePath]];
}

+ (BOOL)jitAvailable {
    const size_t sz = 64 * 1024;
    void *p = mmap(NULL, sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) {
        return NO;
    }
    int rc = mprotect(p, sz, PROT_READ | PROT_EXEC);
    munmap(p, sz);
    return rc == 0;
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
    if (gInit) {
        int ret = gInit(ctx->argc, (const char **)ctx->argv, (const char **)ctx->envp);
        if (ret == 0) {
            if (gMainLoop) gMainLoop();
            if (gCleanup) gCleanup();
        }
    }
    free(ctx);
    return NULL;
}

+ (BOOL)startWithArguments:(NSArray<NSString *> *)arguments
                completion:(void (^_Nullable)(NSString *_Nullable))completion {
    if (!gHandle) {
        NSString *path = [self enginePath];
        gHandle = dlopen(path.fileSystemRepresentation, RTLD_LOCAL);
        if (!gHandle) {
            const char *err = dlerror();
            if (completion) {
                completion([NSString stringWithFormat:@"dlopen 失败: %s", err ? err : "unknown"]);
            }
            return NO;
        }
        gInit = (mst_qemu_init_t)dlsym(gHandle, "qemu_init");
        gMainLoop = (mst_qemu_main_loop_t)dlsym(gHandle, "qemu_main_loop");
        gCleanup = (mst_qemu_cleanup_t)dlsym(gHandle, "qemu_cleanup");
        if (!gInit || !gMainLoop || !gCleanup) {
            if (completion) {
                completion(@"引擎符号缺失：qemu_init / qemu_main_loop / qemu_cleanup");
            }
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

    mst_thread_ctx *ctx = (mst_thread_ctx *)calloc(1, sizeof(mst_thread_ctx));
    if (!ctx) {
        if (completion) completion(@"内存不足");
        return NO;
    }
    ctx->argc = (int)full.count;
    ctx->argv = mst_cstr_array(full);
    ctx->envp = (char **)environ;

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    size_t stack = 8 * 1024 * 1024;
    pthread_attr_setstacksize(&attr, stack);
    pthread_t tid;
    int rc = pthread_create(&tid, &attr, mst_qemu_thread, ctx);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        mst_free_array(ctx->argv, full.count);
        free(ctx);
        if (completion) completion([NSString stringWithFormat:@"pthread_create 失败: %d", rc]);
        return NO;
    }
    pthread_detach(tid);
    if (completion) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            completion(nil);
        });
    }
    return YES;
}

@end
