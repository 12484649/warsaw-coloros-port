/*
 * xmchgshim.c - ColorOS 17 ICharger/default shim for Redmi K90 Ultra (warsaw)
 *
 * Bridges Xiaomi fast-charge sysfs (/sys/class/xm_power/charger/charger_common/
 * with fallback to /sys/class/qcom-battery/) into ColorOS 17 getChgConfig (tx 128):
 *   - flag == 1, extra contains "Update": merges "uiIconType" & "uiPower" into orighal JSON
 *   - flag == 2 (legacy chargertechnology): returns "0" / "1" / "3"
 *   - flag == 3 (legacy chargewattage):     returns integer Watts string (e.g. "100")
 *   - All other transactions/flags: transparently forwarded via AParcel_appendFrom to
 *     vendor.oplus.hardware.charger.ICharger/orighal.
 *
 * Linked directly against Android bionic libc.so + liblog.so + libbinder_ndk.so.
 */
#include <stddef.h>
#include <stdint.h>

/* ---- Minimal bionic + libbinder_ndk + liblog declarations (no glibc headers) ---- */
typedef int32_t binder_status_t;
typedef uint32_t transaction_code_t;
typedef uint32_t binder_flags_t;
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;
typedef int (*AParcel_stringAllocator)(void *stringData, int32_t length, char **buffer);

#define STATUS_OK 0
#define STATUS_FAILED_TRANSACTION (-74)
#define ANDROID_LOG_INFO 4
#define ANDROID_LOG_ERROR 6
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CLOEXEC 02000000

typedef long pthread_t;
typedef void (*init_fn)(void);
struct bionic_structors { init_fn *preinit, *init, *fini; };

extern void __libc_init(void *raw_args, void (*onexit)(void),
                        int (*slingshot)(int, char **, char **),
                        const struct bionic_structors *structors);
extern int __android_log_print(int prio, const char *tag, const char *fmt, ...);

extern int open(const char *path, int flags, ...);
extern long read(int fd, void *buf, size_t count);
extern long write(int fd, const void *buf, size_t count);
extern int close(int fd);
extern unsigned int sleep(unsigned int seconds);
extern int usleep(unsigned int usec);
struct pthread_attr_t;
extern int pthread_create(pthread_t *thread, const struct pthread_attr_t *attr,
                          void *(*start_routine)(void *), void *arg);
extern int pthread_detach(pthread_t thread);
extern void *malloc(size_t size);
extern void free(void *ptr);
extern size_t strlen(const char *s);
extern int strcmp(const char *a, const char *b);
extern char *strstr(const char *haystack, const char *needle);
extern void *memcpy(void *dst, const void *src, size_t n);
extern int snprintf(char *str, size_t size, const char *fmt, ...);
extern int atoi(const char *s);

extern AIBinder *AServiceManager_waitForService(const char *instance);
extern binder_status_t AServiceManager_addService(AIBinder *binder, const char *instance);
extern void ABinderProcess_setThreadPoolMaxThreadCount(uint32_t numThreads);
extern void ABinderProcess_startThreadPool(void);
extern void ABinderProcess_joinThreadPool(void);

extern AIBinder_Class *AIBinder_Class_define(
    const char *interfaceDescriptor,
    void *(*onCreate)(void *args),
    void (*onDestroy)(void *userData),
    binder_status_t (*onTransact)(AIBinder *binder, transaction_code_t code,
                                  const AParcel *in, AParcel *out));
extern AIBinder *AIBinder_new(const AIBinder_Class *clazz, void *args);
extern int AIBinder_associateClass(AIBinder *binder, const AIBinder_Class *clazz);
extern void AIBinder_markVintfStability(AIBinder *binder);
extern int AIBinder_isAlive(const AIBinder *binder);
extern void AIBinder_decStrong(AIBinder *binder);
extern binder_status_t AIBinder_prepareTransaction(AIBinder *binder, AParcel **in);
extern binder_status_t AIBinder_transact(AIBinder *binder, transaction_code_t code,
                                         AParcel **in, AParcel **out, binder_flags_t flags);

extern int32_t AParcel_getDataPosition(const AParcel *parcel);
extern binder_status_t AParcel_setDataPosition(const AParcel *parcel, int32_t position);
extern int32_t AParcel_getDataSize(const AParcel *parcel);
extern binder_status_t AParcel_appendFrom(const AParcel *fromParcel, AParcel *toParcel,
                                          int32_t start, int32_t size);
extern void AParcel_delete(AParcel *parcel);
extern binder_status_t AParcel_readInt32(const AParcel *parcel, int32_t *value);
extern binder_status_t AParcel_writeInt32(AParcel *parcel, int32_t value);
extern binder_status_t AParcel_readString(const AParcel *parcel, void *stringData,
                                          AParcel_stringAllocator allocator);
extern binder_status_t AParcel_writeString(AParcel *parcel, const char *string, int32_t length);
extern binder_status_t AParcel_readStatusHeader(const AParcel *parcel, AStatus **status);
extern binder_status_t AParcel_writeStatusHeader(AParcel *parcel, const AStatus *status);
extern AStatus *AStatus_newOk(void);
extern int AStatus_isOk(const AStatus *status);
extern void AStatus_delete(AStatus *status);

#define TAG "XmChgShim"
#define IFACE_DESC "vendor.oplus.hardware.charger.ICharger"
#define ORIG_SVC   "vendor.oplus.hardware.charger.ICharger/orighal"
#define DEF_SVC    "vendor.oplus.hardware.charger.ICharger/default"
#define TX_GET_FAST_CHARGE 24
#define TX_GET_CHG_CONFIG  128

static AIBinder_Class *g_clazz = NULL;
static AIBinder *g_orig = NULL;
static int g_last_icon = -1;
static int g_last_watt = -1;

static int read_sysfs_str(const char *path, char *buf, size_t sz) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    long n = read(fd, buf, sz - 1);
    close(fd);
    if (n < 0) return -1;
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' ')) {
        buf[--n] = '\0';
    }
    return 0;
}

static int read_sysfs_int(const char *path, int *out) {
    char buf[32];
    if (read_sysfs_str(path, buf, sizeof(buf)) != 0 || buf[0] == '\0') return -1;
    *out = atoi(buf);
    return 0;
}

struct fastchg_state {
    int qct;
    int pmax;
    char real_type[32];
};

static int battery_is_charging(void) {
    char status[32];
    return read_sysfs_str("/sys/class/power_supply/battery/status", status, sizeof(status)) == 0 &&
           (strcmp(status, "Charging") == 0 || strcmp(status, "Full") == 0);
}

static int read_fastchg_state(struct fastchg_state *state, int require_real_type) {
    if (read_sysfs_int("/sys/class/xm_power/charger/charger_common/quick_charge_type", &state->qct) == 0 &&
        read_sysfs_int("/sys/class/xm_power/charger/charger_common/power_max", &state->pmax) == 0) {
        int result = read_sysfs_str("/sys/class/xm_power/charger/charger_common/real_type",
                                    state->real_type, sizeof(state->real_type));
        if (!require_real_type || (result == 0 && state->real_type[0] != '\0')) return 0;
    }
    if (read_sysfs_int("/sys/class/qcom-battery/quick_charge_type", &state->qct) == 0 &&
        read_sysfs_int("/sys/class/qcom-battery/power_max", &state->pmax) == 0) {
        int result = read_sysfs_str("/sys/class/qcom-battery/real_type",
                                    state->real_type, sizeof(state->real_type));
        if (!require_real_type || (result == 0 && state->real_type[0] != '\0')) return 0;
    }
    return -1;
}

static int is_fastchg(const struct fastchg_state *state) {
    return state->qct > 0 && strcmp(state->real_type, "SDP") != 0 &&
           strcmp(state->real_type, "USB") != 0 && strcmp(state->real_type, "Unknown") != 0;
}

static void read_xiaomi_fastchg(int *out_icon, int *out_watt) {
    *out_icon = 0;
    *out_watt = 0;

    struct fastchg_state state = {0};
    if (!battery_is_charging() || read_fastchg_state(&state, 0) != 0 || !is_fastchg(&state)) return;

    int icon = (state.qct >= 3) ? 3 : 1; /* 1=fast charge, 3=SuperVOOC */
    int watt = (state.pmax > 0) ? state.pmax : 18;
    *out_icon = icon;
    *out_watt = watt;

    if (icon != g_last_icon || watt != g_last_watt) {
        g_last_icon = icon;
        g_last_watt = watt;
        __android_log_print(ANDROID_LOG_INFO, TAG,
            "Xiaomi fastchg: qct=%d pmax=%d real_type=%s -> uiIconType=%d uiPower=%dW",
            state.qct, state.pmax, state.real_type, icon, watt);
    }
}

static int emit_battery_uevent(void) {
    int fd = open("/sys/class/power_supply/battery/uevent", O_WRONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    static const char change[] = "change\n";
    long n = write(fd, change, sizeof(change) - 1);
    close(fd);
    return n == sizeof(change) - 1;
}

static void *watch_fastchg(void *arg) {
    (void)arg;
    struct fastchg_state last = {0};

    for (;;) {
        if (!battery_is_charging()) {
            last.qct = 0;
            sleep(3);
            continue;
        }

        struct fastchg_state state = {0};
        if (read_fastchg_state(&state, 1) == 0 &&
            (state.qct != last.qct || state.pmax != last.pmax ||
             strcmp(state.real_type, last.real_type) != 0)) {
            last = state;
            if (is_fastchg(&state)) {
                /* xm_power upgrades charging without notifying the battery supply. */
                int sent = emit_battery_uevent();
                usleep(300000);
                sent += emit_battery_uevent();
                __android_log_print(ANDROID_LOG_INFO, TAG,
                    "Fast charge changed: qct=%d pmax=%d real_type=%s, uevents=%d/2",
                    state.qct, state.pmax, state.real_type, sent);
            }
        }
        sleep(1);
    }
    return NULL;
}

static int alloc_str_cb(void *stringData, int32_t length, char **buffer) {
    char **out = (char **)stringData;
    if (length < 0) {
        *out = NULL;
        *buffer = NULL;
        return 1;
    }
    char *mem = (char *)malloc((size_t)length + 1);
    if (!mem) return 0;
    mem[length] = '\0';
    *out = mem;
    *buffer = mem;
    return 1;
}

static AIBinder *get_orig(void) {
    if (g_orig && AIBinder_isAlive(g_orig)) return g_orig;
    if (g_orig) {
        AIBinder_decStrong(g_orig);
        g_orig = NULL;
    }
    g_orig = AServiceManager_waitForService(ORIG_SVC);
    if (g_orig && g_clazz) {
        AIBinder_associateClass(g_orig, g_clazz);
    }
    return g_orig;
}

static binder_status_t forward_raw(transaction_code_t code, const AParcel *in,
                                   int32_t in_start, AParcel *out) {
    AIBinder *orig = get_orig();
    if (!orig) return STATUS_FAILED_TRANSACTION;

    AParcel *fwd_in = NULL;
    AParcel *fwd_out = NULL;
    binder_status_t st = AIBinder_prepareTransaction(orig, &fwd_in);
    if (st != STATUS_OK) return st;

    int32_t total = AParcel_getDataSize(in);
    if (total > in_start) {
        st = AParcel_appendFrom(in, fwd_in, in_start, total - in_start);
        if (st != STATUS_OK) {
            AParcel_delete(fwd_in);
            return st;
        }
    }

    st = AIBinder_transact(orig, code, &fwd_in, &fwd_out, 0);
    if (st != STATUS_OK) {
        if (fwd_out) AParcel_delete(fwd_out);
        return st;
    }

    if (fwd_out) {
        int32_t rsize = AParcel_getDataSize(fwd_out);
        if (rsize > 0) {
            st = AParcel_appendFrom(fwd_out, out, 0, rsize);
        }
        AParcel_delete(fwd_out);
    }
    return st;
}

static binder_status_t write_ok_int32(AParcel *out, int32_t v) {
    AStatus *ok = AStatus_newOk();
    binder_status_t st = AParcel_writeStatusHeader(out, ok);
    AStatus_delete(ok);
    if (st != STATUS_OK) return st;
    return AParcel_writeInt32(out, v);
}

static binder_status_t write_ok_string(AParcel *out, const char *s) {
    AStatus *ok = AStatus_newOk();
    binder_status_t st = AParcel_writeStatusHeader(out, ok);
    AStatus_delete(ok);
    if (st != STATUS_OK) return st;
    return AParcel_writeString(out, s, (int32_t)strlen(s));
}

static binder_status_t handle_update_json(const AParcel *in, int32_t in_start,
                                          AParcel *out, int icon, int watt) {
    AIBinder *orig = get_orig();
    char *orig_json = NULL;

    if (orig) {
        AParcel *fwd_in = NULL;
        AParcel *fwd_out = NULL;
        if (AIBinder_prepareTransaction(orig, &fwd_in) == STATUS_OK) {
            int32_t total = AParcel_getDataSize(in);
            if (total > in_start) {
                AParcel_appendFrom(in, fwd_in, in_start, total - in_start);
            }
            if (AIBinder_transact(orig, TX_GET_CHG_CONFIG, &fwd_in, &fwd_out, 0) == STATUS_OK && fwd_out) {
                AStatus *rst = NULL;
                if (AParcel_readStatusHeader(fwd_out, &rst) == STATUS_OK && rst && AStatus_isOk(rst)) {
                    AParcel_readString(fwd_out, &orig_json, alloc_str_cb);
                }
                if (rst) AStatus_delete(rst);
                AParcel_delete(fwd_out);
            }
        }
    }

    char out_buf[4096];
    if (orig_json && orig_json[0] == '{') {
        /* Find last '}' and merge uiIconType & uiPower if not already non-zero */
        size_t len = strlen(orig_json);
        while (len > 0 && orig_json[len - 1] != '}') len--;
        if (len > 1 && len + 96 < sizeof(out_buf)) {
            int has_fields = 0;
            for (size_t i = 1; i + 1 < len; i++) {
                if (orig_json[i] != ' ' && orig_json[i] != '\n' && orig_json[i] != '\r') {
                    has_fields = 1;
                    break;
                }
            }
            memcpy(out_buf, orig_json, len - 1);
            snprintf(out_buf + (len - 1), sizeof(out_buf) - (len - 1),
                     "%s\"uiIconType\":%d,\"uiPower\":%d}",
                     has_fields ? "," : "", icon, watt);
        } else {
            snprintf(out_buf, sizeof(out_buf), "{\"uiIconType\":%d,\"uiPower\":%d}", icon, watt);
        }
    } else {
        snprintf(out_buf, sizeof(out_buf), "{\"uiIconType\":%d,\"uiPower\":%d}", icon, watt);
    }

    if (orig_json) free(orig_json);
    return write_ok_string(out, out_buf);
}

static void *on_create(void *args) { return args; }
static void on_destroy(void *userData) { (void)userData; }

static binder_status_t on_transact(AIBinder *binder, transaction_code_t code,
                                   const AParcel *in, AParcel *out) {
    (void)binder;
    int32_t in_start = AParcel_getDataPosition(in);

    if (code == TX_GET_FAST_CHARGE) {
        int icon = 0, watt = 0;
        read_xiaomi_fastchg(&icon, &watt);
        return write_ok_int32(out, (icon > 0) ? 1 : 0);
    }

    if (code == TX_GET_CHG_CONFIG) {
        int32_t flag = -1;
        char *extra = NULL;
        int32_t arg3 = 0;
        if (AParcel_readInt32(in, &flag) == STATUS_OK) {
            AParcel_readString(in, &extra, alloc_str_cb);
            AParcel_readInt32(in, &arg3);
            int icon = 0, watt = 0;
            read_xiaomi_fastchg(&icon, &watt);
            int is_empty = (!extra || extra[0] == '\0');

            if ((flag == 0 && is_empty) || flag == 2) {
                if (extra) free(extra);
                char s[16];
                snprintf(s, sizeof(s), "%d", icon);
                return write_ok_string(out, s);
            }
            if ((flag == 1 && is_empty) || flag == 3) {
                if (extra) free(extra);
                char s[16];
                snprintf(s, sizeof(s), "%d", watt);
                return write_ok_string(out, s);
            }
            if (flag == 1 && extra && strstr(extra, "Update") != NULL) {
                free(extra);
                return handle_update_json(in, in_start, out, icon, watt);
            }
            if (extra) free(extra);
        }
        AParcel_setDataPosition(in, in_start);
    }

    return forward_raw(code, in, in_start, out);
}

int main(int argc, char **argv, char **envp) {
    (void)argc;
    (void)argv;
    (void)envp;
    __android_log_print(ANDROID_LOG_INFO, TAG, "warsaw xmchgshim starting...");

    ABinderProcess_setThreadPoolMaxThreadCount(4);
    ABinderProcess_startThreadPool();

    g_clazz = AIBinder_Class_define(IFACE_DESC, on_create, on_destroy, on_transact);
    get_orig();
    __android_log_print(ANDROID_LOG_INFO, TAG, "connected to %s (%p)", ORIG_SVC, g_orig);

    AIBinder *svc = AIBinder_new(g_clazz, NULL);
    AIBinder_markVintfStability(svc);

    binder_status_t st = AServiceManager_addService(svc, DEF_SVC);
    __android_log_print(ANDROID_LOG_INFO, TAG, "addService(%s) status=%d", DEF_SVC, st);

    if (st == STATUS_OK) {
        pthread_t watcher;
        int err = pthread_create(&watcher, NULL, watch_fastchg, NULL);
        if (err == 0) {
            pthread_detach(watcher);
        } else {
            __android_log_print(ANDROID_LOG_ERROR, TAG, "Fast charge watcher start failed: %d", err);
        }
    }

    ABinderProcess_joinThreadPool();
    return 0;
}

static const struct bionic_structors g_bionic_structors = { 0, 0, 0 };
static void _start_main(void *raw_args) __attribute__((used));
static void _start_main(void *raw_args) {
    __libc_init(raw_args, NULL, main, &g_bionic_structors);
}
__asm__(
    ".text\n"
    ".global _start\n"
    ".type _start, %function\n"
    "_start:\n"
    "  mov x0, sp\n"
    "  b _start_main\n"
);
