/*
 * warsaw_touch_bridge.c
 *
 * Minimal static aarch64 C /dev/binder AIDL bridge implementing
 * vendor.oplus.hardware.touch.IOplusTouch/default (V2, @VintfStability)
 * for ColorOS 17 on Redmi K90 Ultra (warsaw), forwarding (dId=0, nodeFlag=1)
 * double-tap-to-wake writes to Xiaomi's vendor AIDL service
 * vendor.xiaomi.hw.touchfeature.ITouchFeature/default (mode 14).
 *
 * Architecture:
 * - Main thread owns a dedicated /dev/binder fd for serving IOplusTouch/default.
 * - Worker thread owns a separate /dev/binder fd (isolated binder_proc) for
 *   client calls to IServiceManager & ITouchFeature/default, eliminating any
 *   nested BR_TRANSACTION/BR_REPLY interleaving.
 * - Because Xiaomi's ITouchFeature.getModeCurValue(0, 14) returns 0 on warsaw
 *   even when double-tap wake is active, touchReadNodeFile(0, 1) returns the
 *   last successfully written state cached in the bridge ("0" or "1").
 * - Unsupported nodes (including dId=1 and nodeFlag=21) return not-supported /
 *   null string / -1 so ColorOS preserves its safe fallback behavior.
 *
 * Build (WSL):
 *   aarch64-linux-gnu-gcc -O2 -Wall -Wextra -static -pthread \
 *       -o warsaw_touch_bridge native/warsaw_touch_bridge.c
 */
#define _GNU_SOURCE
/* Do NOT define BINDER_IPC_32BIT: binder.h checks #ifdef, so 64-bit leaves it undefined. */

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/android/binder.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define BINDER_MAP_SIZE          (128 * 1024)
#define INVALID_HANDLE           UINT32_MAX

/* android.os.IServiceManager (Android 15-17 AIDL) */
#define SM_DESC                  "android.os.IServiceManager"
#define SM_GET_SERVICE_TX        1
#define SM_CHECK_SERVICE_TX      2
#define SM_ADD_SERVICE_TX        5

/* vendor.oplus.hardware.touch.IOplusTouch V2 */
#define OPLUS_TOUCH_DESC         "vendor.oplus.hardware.touch.IOplusTouch"
#define OPLUS_TOUCH_SVC          "vendor.oplus.hardware.touch.IOplusTouch/default"
#define OPLUS_TOUCH_VERSION      2
#define OPLUS_TOUCH_HASH         "ef41c5fab372bb5ad6a417f606845c87cf0e9b17"

#define TX_INITIALIZE            1
#define TX_IS_SUPPORTED          2
#define TX_READ_NODE             3
#define TX_WRITE_NODE            4
#define TX_WRITE_BT_INFO         5
#define TX_WRITE_NODE_ONEWAY     6
#define TX_NOTIFY_CLIENT         7
#define TX_REGISTER_CB           8
#define TX_UNREGISTER_CB         9
#define TX_GET_HASH              16777214u
#define TX_GET_VERSION           16777215u
#define TX_INTERFACE             0x5f4e5446u /* IBinder::INTERFACE_TRANSACTION ('_NTF') */
#define TX_PING                  0x5f504e47u /* IBinder::PING_TRANSACTION ('_PNG') */

/* vendor.xiaomi.hw.touchfeature.ITouchFeature V1 */
#define XM_TOUCH_DESC            "vendor.xiaomi.hw.touchfeature.ITouchFeature"
#define XM_TOUCH_SVC             "vendor.xiaomi.hw.touchfeature.ITouchFeature/default"
#define XM_TX_SET_MODE_VALUE     9
#define XM_MODE_DOUBLETAP        14

/* Parcel header & stability (matches warsaw_fan_misc_bridge.c; verified with system_server on Android 17) */
#define HEADER_MAGIC_SYST        0x53595354u
#define STABILITY_SYSTEM         0x0c
#define DUMP_FLAG_DEFAULT        8
#define LOCAL_BINDER_PTR         0x0000000022334455ULL
#define LOCAL_COOKIE_PTR         0x0000000099887766ULL

static volatile sig_atomic_t g_stop = 0;
static int g_verbose = 0;
static int g_use_kmsg = 0;

static void on_signal(int sig) {
    (void)sig;
    g_stop = 1;
}

static void log_msg(const char *fmt, ...) {
    if (!g_use_kmsg && !g_verbose) return;
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);

    if (g_use_kmsg) {
        int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
        if (fd >= 0) {
            dprintf(fd, "<6>warsaw_touch_bridge: %s\n", buf);
            close(fd);
        }
    }
    if (g_verbose) {
        fprintf(stderr, "warsaw_touch_bridge: %s\n", buf);
        fflush(stderr);
    }
}

static void sleep_ms(unsigned int ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000u;
    ts.tv_nsec = (long)(ms % 1000u) * 1000000L;
    while (nanosleep(&ts, &ts) == -1 && errno == EINTR && !g_stop) {
    }
}

/* ---- Minimal Parcel helpers ---- */
typedef struct {
    uint8_t *buf;
    size_t   cap;
    size_t   pos;
} parcel_w_t;

typedef struct {
    const uint8_t *buf;
    size_t         len;
    size_t         pos;
} parcel_r_t;

static void pw_init(parcel_w_t *p, uint8_t *buf, size_t cap) {
    p->buf = buf;
    p->cap = cap;
    p->pos = 0;
}

static int pw_u32(parcel_w_t *p, uint32_t v) {
    if (p->pos + 4 > p->cap) return -1;
    memcpy(p->buf + p->pos, &v, 4);
    p->pos += 4;
    return 0;
}

static int pw_i32(parcel_w_t *p, int32_t v) {
    return pw_u32(p, (uint32_t)v);
}

static int pw_str16_ascii(parcel_w_t *p, const char *s) {
    if (!s) {
        return pw_i32(p, -1);
    }
    size_t n = strlen(s);
    size_t bytes = (n + 1u) * 2u;
    size_t padded = (bytes + 3u) & ~3u;
    if (p->pos + 4u + padded > p->cap) return -1;
    pw_i32(p, (int32_t)n);
    for (size_t i = 0; i < n; i++) {
        p->buf[p->pos++] = (uint8_t)s[i];
        p->buf[p->pos++] = 0;
    }
    p->buf[p->pos++] = 0;
    p->buf[p->pos++] = 0;
    while (p->pos & 3u) p->buf[p->pos++] = 0;
    return 0;
}

static int pw_interface_token(parcel_w_t *p, const char *desc) {
    if (pw_u32(p, 0x80000000u) != 0) return -1; /* strictModePolicy */
    if (pw_i32(p, -1) != 0) return -1;          /* workSourceUid */
    if (pw_u32(p, HEADER_MAGIC_SYST) != 0) return -1;
    return pw_str16_ascii(p, desc);
}

static int pr_i32(parcel_r_t *p, int32_t *out) {
    if (p->pos + 4u > p->len) return -1;
    memcpy(out, p->buf + p->pos, 4);
    p->pos += 4u;
    return 0;
}

static int pr_str16_ascii(parcel_r_t *p, char *out, size_t out_sz) {
    int32_t n = 0;
    if (pr_i32(p, &n) != 0) return -1;
    if (n < 0) {
        if (out && out_sz > 0) out[0] = '\0';
        return 0;
    }
    if ((size_t)n > 4096u) return -1;
    size_t bytes = ((size_t)n + 1u) * 2u;
    size_t padded = (bytes + 3u) & ~3u;
    if (p->pos + padded > p->len) return -1;
    if (out && out_sz > 0) {
        size_t k = 0;
        for (int32_t i = 0; i < n; i++) {
            uint8_t lo = p->buf[p->pos + (size_t)i * 2u];
            if (k + 1u < out_sz) out[k++] = (char)lo;
        }
        out[k] = '\0';
    }
    p->pos += padded;
    return 0;
}

static int pr_skip_interface_token(parcel_r_t *p, char *desc_out, size_t desc_sz) {
    int32_t strict = 0, ws = 0, magic = 0;
    if (pr_i32(p, &strict) != 0) return -1;
    if (pr_i32(p, &ws) != 0) return -1;
    if (pr_i32(p, &magic) != 0) return -1;
    return pr_str16_ascii(p, desc_out, desc_sz);
}

/* ---- Low-level binder helpers ---- */
static int binder_open_fd(void **mapped_out) {
    int fd = open("/dev/binder", O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        log_msg("open /dev/binder failed: errno=%d", errno);
        return -1;
    }
    struct binder_version ver;
    memset(&ver, 0, sizeof(ver));
    if (ioctl(fd, BINDER_VERSION, &ver) < 0 || ver.protocol_version != 8) {
        log_msg("unexpected binder protocol version=%d errno=%d", ver.protocol_version, errno);
        close(fd);
        return -1;
    }
    void *mapped = mmap(NULL, BINDER_MAP_SIZE, PROT_READ, MAP_PRIVATE, fd, 0);
    if (mapped == MAP_FAILED) {
        log_msg("mmap /dev/binder failed: errno=%d", errno);
        close(fd);
        return -1;
    }
    uint32_t max_threads = 0;
    ioctl(fd, BINDER_SET_MAX_THREADS, &max_threads);
    if (mapped_out) *mapped_out = mapped;
    return fd;
}

static int binder_write_only(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t rem = len;
    while (rem > 0) {
        struct binder_write_read bwr;
        memset(&bwr, 0, sizeof(bwr));
        bwr.write_buffer = (binder_uintptr_t)p;
        bwr.write_size = rem;
        if (ioctl(fd, BINDER_WRITE_READ, &bwr) < 0) {
            if (errno == EINTR) continue;
            log_msg("binder_write_only ioctl failed: errno=%d", errno);
            return -1;
        }
        if (bwr.write_consumed == 0) {
            log_msg("binder_write_only made no progress (rem=%zu)", rem);
            return -1;
        }
        p += bwr.write_consumed;
        rem -= bwr.write_consumed;
    }
    return 0;
}

static void binder_free_buffer(int fd, binder_uintptr_t ptr) {
    if (!ptr) return;
    struct {
        uint32_t cmd;
        binder_uintptr_t ptr;
    } __attribute__((packed)) msg;
    msg.cmd = BC_FREE_BUFFER;
    msg.ptr = ptr;
    binder_write_only(fd, &msg, sizeof(msg));
}

static void binder_ref_cmd(int fd, uint32_t cmd, uint32_t handle) {
    if (handle == INVALID_HANDLE || handle == 0) return;
    struct {
        uint32_t cmd;
        uint32_t target;
    } __attribute__((packed)) msg;
    msg.cmd = cmd;
    msg.target = handle;
    binder_write_only(fd, &msg, sizeof(msg));
}

static void binder_ack_node_ref(int fd, uint32_t br_cmd, const struct binder_ptr_cookie *pc) {
    if (br_cmd != BR_INCREFS && br_cmd != BR_ACQUIRE) return;
    struct {
        uint32_t cmd;
        struct binder_ptr_cookie pc;
    } __attribute__((packed)) ack;
    ack.cmd = (br_cmd == BR_INCREFS) ? BC_INCREFS_DONE : BC_ACQUIRE_DONE;
    ack.pc = *pc;
    binder_write_only(fd, &ack, sizeof(ack));
}

static void binder_send_reply(int fd, const uint8_t *data, size_t len) {
    struct {
        uint32_t cmd;
        struct binder_transaction_data tr;
    } __attribute__((packed)) msg;
    memset(&msg, 0, sizeof(msg));
    msg.cmd = BC_REPLY;
    msg.tr.data_size = len;
    msg.tr.offsets_size = 0;
    msg.tr.data.ptr.buffer = (binder_uintptr_t)data;
    msg.tr.data.ptr.offsets = 0;
    binder_write_only(fd, &msg, sizeof(msg));
}

/*
 * Perform a synchronous BC_TRANSACTION on a client-only or pre-looper binder fd.
 * Returns:
 *   0 on BR_REPLY (reply copied into *reply_tr_out; caller MUST call binder_free_buffer)
 *  -2 on BR_DEAD_REPLY
 *  -1 on other failure
 */
static int binder_transact_sync(int fd,
                                uint32_t handle,
                                uint32_t code,
                                const uint8_t *data,
                                size_t data_size,
                                const binder_size_t *offsets,
                                size_t offsets_size,
                                struct binder_transaction_data *reply_tr_out) {
    struct {
        uint32_t cmd;
        struct binder_transaction_data tr;
    } __attribute__((packed)) tx;
    memset(&tx, 0, sizeof(tx));
    tx.cmd = BC_TRANSACTION;
    tx.tr.target.handle = handle;
    tx.tr.code = code;
    tx.tr.flags = 0;
    tx.tr.data_size = data_size;
    tx.tr.offsets_size = offsets_size;
    tx.tr.data.ptr.buffer = (binder_uintptr_t)data;
    tx.tr.data.ptr.offsets = (binder_uintptr_t)offsets;

    uint8_t rbuf[1024];
    struct binder_write_read bwr;
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&tx;
    bwr.write_size = sizeof(tx);

    for (int iter = 0; iter < 32 && !g_stop; iter++) {
        bwr.read_buffer = (binder_uintptr_t)rbuf;
        bwr.read_size = sizeof(rbuf);
        bwr.read_consumed = 0;
        if (ioctl(fd, BINDER_WRITE_READ, &bwr) < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        bwr.write_size = 0;
        bwr.write_consumed = 0;

        size_t pos = 0;
        while (pos + 4u <= bwr.read_consumed) {
            uint32_t cmd = 0;
            memcpy(&cmd, rbuf + pos, 4);
            pos += 4u;

            if (cmd == BR_NOOP || cmd == BR_TRANSACTION_COMPLETE || cmd == BR_SPAWN_LOOPER) {
                continue;
            } else if (cmd == BR_REPLY) {
                if (pos + sizeof(*reply_tr_out) > bwr.read_consumed) return -1;
                memcpy(reply_tr_out, rbuf + pos, sizeof(*reply_tr_out));
                return 0;
            } else if (cmd == BR_DEAD_REPLY) {
                return -2;
            } else if (cmd == BR_FAILED_REPLY) {
                return -1;
            } else if (cmd == BR_INCREFS || cmd == BR_ACQUIRE ||
                       cmd == BR_RELEASE || cmd == BR_DECREFS) {
                if (pos + sizeof(struct binder_ptr_cookie) > bwr.read_consumed) return -1;
                struct binder_ptr_cookie pc;
                memcpy(&pc, rbuf + pos, sizeof(pc));
                pos += sizeof(pc);
                binder_ack_node_ref(fd, cmd, &pc);
            } else if (cmd == BR_DEAD_BINDER || cmd == BR_CLEAR_DEATH_NOTIFICATION_DONE) {
                pos += sizeof(binder_uintptr_t);
            } else if (cmd == BR_ERROR) {
                pos += 4u;
            } else {
                log_msg("binder_transact_sync: unexpected br cmd=0x%x", cmd);
                return -1;
            }
        }
    }
    return -1;
}

static int register_service(int srv_fd, const char *svc_name) {
    uint8_t pbuf[512];
    parcel_w_t pw;
    pw_init(&pw, pbuf, sizeof(pbuf));

    pw_interface_token(&pw, SM_DESC);
    pw_str16_ascii(&pw, svc_name);

    binder_size_t obj_off = pw.pos;
    struct flat_binder_object obj;
    memset(&obj, 0, sizeof(obj));
    obj.hdr.type = BINDER_TYPE_BINDER;
    obj.flags = 0x13; /* priority 19; do NOT set FLAT_BINDER_FLAG_ACCEPTS_FDS */
    obj.binder = LOCAL_BINDER_PTR;
    obj.cookie = LOCAL_COOKIE_PTR;
    if (pw.pos + sizeof(obj) > pw.cap) return -1;
    memcpy(pw.buf + pw.pos, &obj, sizeof(obj));
    pw.pos += sizeof(obj);

    pw_i32(&pw, STABILITY_SYSTEM);
    pw_i32(&pw, 0); /* allowIsolated = false */
    pw_i32(&pw, DUMP_FLAG_DEFAULT);

    struct binder_transaction_data rep;
    int rc = binder_transact_sync(srv_fd, 0, SM_ADD_SERVICE_TX,
                                  pw.buf, pw.pos, &obj_off, sizeof(obj_off), &rep);
    if (rc != 0) {
        log_msg("addService(%s) transact rc=%d", svc_name, rc);
        return -1;
    }

    int32_t status = -999;
    if (rep.data_size >= 4u) {
        memcpy(&status, (const void *)rep.data.ptr.buffer, 4);
    }
    binder_free_buffer(srv_fd, rep.data.ptr.buffer);
    log_msg("addService(%s) status=%d size=%llu flags=0x%x",
            svc_name, status, (unsigned long long)rep.data_size, rep.flags);
    return (status == 0) ? 0 : -1;
}

static uint32_t check_service_handle(int cli_fd, const char *svc_name) {
    uint8_t pbuf[256];
    parcel_w_t pw;
    pw_init(&pw, pbuf, sizeof(pbuf));

    pw_interface_token(&pw, SM_DESC);
    pw_str16_ascii(&pw, svc_name);

    struct binder_transaction_data rep;
    int rc = binder_transact_sync(cli_fd, 0, SM_CHECK_SERVICE_TX,
                                  pw.buf, pw.pos, NULL, 0, &rep);
    if (rc != 0) {
        return INVALID_HANDLE;
    }

    uint32_t found = INVALID_HANDLE;
    int32_t status = -999;
    if (rep.data_size >= 4u) {
        memcpy(&status, (const void *)rep.data.ptr.buffer, 4);
    }
    if (status == 0 && rep.offsets_size >= sizeof(binder_size_t)) {
        binder_size_t off0 = 0;
        memcpy(&off0, (const void *)rep.data.ptr.offsets, sizeof(off0));
        if (off0 + sizeof(struct flat_binder_object) <= rep.data_size) {
            struct flat_binder_object fbo;
            memcpy(&fbo, (const uint8_t *)rep.data.ptr.buffer + off0, sizeof(fbo));
            if (fbo.hdr.type == BINDER_TYPE_HANDLE && fbo.handle != 0) {
                found = fbo.handle;
            }
        }
    }
    if (found != INVALID_HANDLE) {
        binder_ref_cmd(cli_fd, BC_ACQUIRE, found);
    }
    binder_free_buffer(cli_fd, rep.data.ptr.buffer);
    return found;
}

/* ---- Shared worker state ---- */
static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_cv_req = PTHREAD_COND_INITIALIZER;
static pthread_cond_t  g_cv_done = PTHREAD_COND_INITIALIZER;

static int      g_dt2w_cached = 0;
static int      g_req_pending = 0;
static int      g_req_val = 0;
static uint64_t g_req_seq = 0;
static uint64_t g_done_seq = 0;
static int      g_done_ok = 0;
static int      g_worker_exit = 0;

static int xm_set_doubletap_once(int cli_fd, uint32_t handle, int val) {
    uint8_t pbuf[256];
    parcel_w_t pw;
    pw_init(&pw, pbuf, sizeof(pbuf));

    pw_interface_token(&pw, XM_TOUCH_DESC);
    pw_i32(&pw, 0); /* touchId = 0 */
    pw_i32(&pw, XM_MODE_DOUBLETAP);
    pw_i32(&pw, val ? 1 : 0);

    struct binder_transaction_data rep;
    int rc = binder_transact_sync(cli_fd, handle, XM_TX_SET_MODE_VALUE,
                                  pw.buf, pw.pos, NULL, 0, &rep);
    if (rc != 0) {
        return rc; /* -2 on dead reply, -1 otherwise */
    }

    int32_t status = -999;
    int32_t ret = -999;
    int has_ret = (rep.data_size >= 8u);
    if (rep.data_size >= 4u) {
        memcpy(&status, (const void *)rep.data.ptr.buffer, 4);
    }
    if (has_ret) {
        memcpy(&ret, (const uint8_t *)rep.data.ptr.buffer + 4u, 4);
    }
    binder_free_buffer(cli_fd, rep.data.ptr.buffer);

    if (g_verbose) {
        log_msg("ITouchFeature.setModeValue(0, 14, %d) -> status=%d ret=%d", val ? 1 : 0, status, ret);
    }
    return (has_ret && status == 0 && ret == 0) ? 0 : -1;
}

static void *xm_worker_main(void *arg) {
    (void)arg;
    void *mapped = NULL;
    int cli_fd = binder_open_fd(&mapped);
    if (cli_fd < 0) {
        log_msg("worker failed to open /dev/binder");
    }
    uint32_t xm_handle = INVALID_HANDLE;

    while (1) {
        int val = 0;
        uint64_t seq = 0;

        pthread_mutex_lock(&g_mu);
        while (!g_req_pending && !g_worker_exit) {
            pthread_cond_wait(&g_cv_req, &g_mu);
        }
        if (g_worker_exit && !g_req_pending) {
            pthread_mutex_unlock(&g_mu);
            break;
        }
        val = g_req_val;
        seq = g_req_seq;
        g_req_pending = 0;
        pthread_mutex_unlock(&g_mu);

        int ok = 0;
        if (cli_fd < 0) {
            cli_fd = binder_open_fd(&mapped);
        }
        if (cli_fd >= 0) {
            const unsigned int backoff_ms[] = { 100, 200, 400, 800, 1000 };
            const size_t max_tries = sizeof(backoff_ms) / sizeof(backoff_ms[0]);
            for (size_t attempt = 0; attempt <= max_tries && !g_stop; attempt++) {
                if (xm_handle == INVALID_HANDLE) {
                    xm_handle = check_service_handle(cli_fd, XM_TOUCH_SVC);
                    if (xm_handle != INVALID_HANDLE) {
                        log_msg("connected to %s (handle=%u)", XM_TOUCH_SVC, xm_handle);
                    }
                }
                if (xm_handle != INVALID_HANDLE) {
                    int rc = xm_set_doubletap_once(cli_fd, xm_handle, val);
                    if (rc == 0) {
                        ok = 1;
                        break;
                    }
                    log_msg("setModeValue(0, 14, %d) failed rc=%d; dropping handle=%u",
                            val, rc, xm_handle);
                    binder_ref_cmd(cli_fd, BC_RELEASE, xm_handle);
                    xm_handle = INVALID_HANDLE;
                }
                if (attempt < max_tries) {
                    sleep_ms(backoff_ms[attempt]);
                }
            }
        }

        pthread_mutex_lock(&g_mu);
        if (ok) {
            g_dt2w_cached = val ? 1 : 0;
        }
        int cached_snap = g_dt2w_cached;
        g_done_ok = ok;
        g_done_seq = seq;
        pthread_cond_broadcast(&g_cv_done);
        pthread_mutex_unlock(&g_mu);

        log_msg("write dt2w=%d ok=%d cached=%d", val ? 1 : 0, ok, cached_snap);
    }

    if (cli_fd >= 0) {
        if (xm_handle != INVALID_HANDLE) {
            binder_ref_cmd(cli_fd, BC_RELEASE, xm_handle);
        }
        if (mapped) munmap(mapped, BINDER_MAP_SIZE);
        close(cli_fd);
    }
    return NULL;
}

static int dispatch_dt2w_write(int val, int wait_reply) {
    struct timespec dl;
    clock_gettime(CLOCK_MONOTONIC, &dl);
    dl.tv_sec += 3;

    pthread_mutex_lock(&g_mu);
    g_req_val = val ? 1 : 0;
    g_req_pending = 1;
    uint64_t my_seq = ++g_req_seq;
    pthread_cond_signal(&g_cv_req);

    if (!wait_reply) {
        pthread_mutex_unlock(&g_mu);
        return 0;
    }

    while (g_done_seq < my_seq && !g_worker_exit) {
        int wr = pthread_cond_timedwait(&g_cv_done, &g_mu, &dl);
        if (wr == ETIMEDOUT) {
            if (g_done_seq >= my_seq) break;
            pthread_mutex_unlock(&g_mu);
            log_msg("dispatch_dt2w_write(%d) timed out", val ? 1 : 0);
            return -1;
        }
    }
    int ok = g_done_ok;
    pthread_mutex_unlock(&g_mu);
    return ok ? 0 : -1;
}

static int get_dt2w_cached(void) {
    pthread_mutex_lock(&g_mu);
    int v = g_dt2w_cached;
    pthread_mutex_unlock(&g_mu);
    return v;
}

static int parse_enable_string(const char *s, int *out_val) {
    if (!s) return -1;
    while (*s && isspace((unsigned char)*s)) s++;
    if (*s == '\0') return -1;
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (end == s) return -1;
    while (*end && isspace((unsigned char)*end)) end++;
    if (*end != '\0') return -1;
    *out_val = (v != 0) ? 1 : 0;
    return 0;
}

/* ---- IOplusTouch V2 transaction handler ---- */
static void handle_transaction(int srv_fd, const struct binder_transaction_data *tr) {
    parcel_r_t pr = { (const uint8_t *)tr->data.ptr.buffer, (size_t)tr->data_size, 0 };
    uint8_t rbuf[512];
    parcel_w_t pw;
    pw_init(&pw, rbuf, sizeof(rbuf));

    char desc[128] = {0};
    int send_reply = !(tr->flags & TF_ONE_WAY);

    if (tr->code == TX_INTERFACE) {
        /* BBinder::onTransact writes raw String16 descriptor with no exception header. */
        pw_str16_ascii(&pw, OPLUS_TOUCH_DESC);
    } else if (tr->code == TX_PING) {
        /* Empty reply. */
    } else if (tr->code == TX_GET_VERSION) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, OPLUS_TOUCH_VERSION);
    } else if (tr->code == TX_GET_HASH) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_str16_ascii(&pw, OPLUS_TOUCH_HASH);
    } else if (tr->code == TX_INITIALIZE) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, 0);
    } else if (tr->code == TX_IS_SUPPORTED) {
        int32_t d_id = -1, node_flag = -1;
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pr_i32(&pr, &d_id);
        pr_i32(&pr, &node_flag);
        int32_t sup = (d_id == 0 && node_flag == 1) ? 1 : 0;
        if (g_verbose) {
            log_msg("isTouchNodeSupport(dId=%d, node=%d) -> %d", d_id, node_flag, sup);
        }
        pw_i32(&pw, 0);
        pw_i32(&pw, sup);
    } else if (tr->code == TX_READ_NODE) {
        int32_t d_id = -1, node_flag = -1;
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pr_i32(&pr, &d_id);
        pr_i32(&pr, &node_flag);
        pw_i32(&pw, 0);
        if (d_id == 0 && node_flag == 1) {
            const char *s = get_dt2w_cached() ? "1" : "0";
            if (g_verbose) {
                log_msg("touchReadNodeFile(dId=0, node=1) -> \"%s\"", s);
            }
            pw_str16_ascii(&pw, s);
        } else {
            if (g_verbose) {
                log_msg("touchReadNodeFile(dId=%d, node=%d) -> \"\"", d_id, node_flag);
            }
            /* Non-null empty string avoids NDK std::string UNEXPECTED_NULL and keeps
             * Java ScreenOffGestureService.U0 in its safe catch fallback (nodes = 0). */
            pw_str16_ascii(&pw, "");
        }
    } else if (tr->code == TX_WRITE_NODE || tr->code == TX_WRITE_NODE_ONEWAY) {
        int32_t d_id = -1, node_flag = -1;
        char info[64] = {0};
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        int ok_parse = (pr_i32(&pr, &d_id) == 0 &&
                        pr_i32(&pr, &node_flag) == 0 &&
                        pr_str16_ascii(&pr, info, sizeof(info)) == 0);
        int is_oneway = (tr->code == TX_WRITE_NODE_ONEWAY) || (tr->flags & TF_ONE_WAY);
        int32_t rc = -1;
        if (ok_parse && d_id == 0 && node_flag == 1) {
            int val = 0;
            if (parse_enable_string(info, &val) == 0) {
                rc = dispatch_dt2w_write(val, !is_oneway);
            } else {
                log_msg("touchWriteNodeFile invalid info=\"%s\"", info);
                rc = -1;
            }
        } else if (g_verbose) {
            log_msg("touchWriteNodeFile%s(dId=%d, node=%d, info=\"%s\") -> unsupported",
                    is_oneway ? "OneWay" : "", d_id, node_flag, info);
        }
        if (send_reply) {
            pw_i32(&pw, 0);
            pw_i32(&pw, rc);
        }
    } else if (tr->code == TX_REGISTER_CB || tr->code == TX_UNREGISTER_CB) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        if (g_verbose) {
            log_msg("%s() -> 0", tr->code == TX_REGISTER_CB ? "registerEventCallback" : "unregisterEventCallback");
        }
        pw_i32(&pw, 0);
        pw_i32(&pw, 0);
    } else if (tr->code == TX_WRITE_BT_INFO || tr->code == TX_NOTIFY_CLIENT) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, -1);
    } else {
        if (g_verbose) {
            log_msg("unknown tx code=%u flags=0x%x", tr->code, tr->flags);
        }
        pw_i32(&pw, 0);
        pw_i32(&pw, -1);
    }

    if (send_reply) {
        binder_send_reply(srv_fd, pw.buf, pw.pos);
    }
    binder_free_buffer(srv_fd, tr->data.ptr.buffer);
}

int main(int argc, char **argv) {
    int init_dt2w = -1;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--verbose") == 0) {
            g_verbose = 1;
        } else if (strcmp(argv[i], "--kmsg") == 0) {
            g_use_kmsg = 1;
        } else if (strcmp(argv[i], "--init-dt2w") == 0 && i + 1 < argc) {
            init_dt2w = (atoi(argv[++i]) != 0) ? 1 : 0;
        }
    }

    pthread_condattr_t cattr;
    pthread_condattr_init(&cattr);
    pthread_condattr_setclock(&cattr, CLOCK_MONOTONIC);
    pthread_cond_init(&g_cv_done, &cattr);
    pthread_condattr_destroy(&cattr);

    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGPIPE, SIG_IGN);

    void *mapped = NULL;
    int srv_fd = binder_open_fd(&mapped);
    if (srv_fd < 0) {
        return 1;
    }

    pthread_t worker;
    if (pthread_create(&worker, NULL, xm_worker_main, NULL) != 0) {
        log_msg("pthread_create failed: errno=%d", errno);
        munmap(mapped, BINDER_MAP_SIZE);
        close(srv_fd);
        return 1;
    }

    if (init_dt2w >= 0) {
        /* Do not pre-seed g_dt2w_cached; worker updates it only after HAL confirms. */
        dispatch_dt2w_write(init_dt2w, 0);
    }

    int registered = 0;
    for (int attempt = 0; attempt < 30 && !g_stop; attempt++) {
        if (register_service(srv_fd, OPLUS_TOUCH_SVC) == 0) {
            registered = 1;
            break;
        }
        sleep_ms(500);
    }
    if (!registered) {
        log_msg("failed to register %s; exiting", OPLUS_TOUCH_SVC);
        pthread_mutex_lock(&g_mu);
        g_worker_exit = 1;
        pthread_cond_signal(&g_cv_req);
        pthread_mutex_unlock(&g_mu);
        pthread_join(worker, NULL);
        munmap(mapped, BINDER_MAP_SIZE);
        close(srv_fd);
        return 1;
    }

    log_msg("ready serving %s (V%d)", OPLUS_TOUCH_SVC, OPLUS_TOUCH_VERSION);

    uint32_t enter = BC_ENTER_LOOPER;
    struct binder_write_read bwr;
    uint8_t rbuf[2048];
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&enter;
    bwr.write_size = sizeof(enter);

    while (!g_stop) {
        bwr.read_buffer = (binder_uintptr_t)rbuf;
        bwr.read_size = sizeof(rbuf);
        bwr.read_consumed = 0;
        if (ioctl(srv_fd, BINDER_WRITE_READ, &bwr) < 0) {
            if (errno == EINTR) continue;
            log_msg("looper ioctl failed: errno=%d", errno);
            break;
        }
        bwr.write_size = 0;
        bwr.write_consumed = 0;

        size_t pos = 0;
        while (pos + 4u <= bwr.read_consumed) {
            uint32_t cmd = 0;
            memcpy(&cmd, rbuf + pos, 4);
            pos += 4u;

            if (cmd == BR_NOOP || cmd == BR_TRANSACTION_COMPLETE || cmd == BR_SPAWN_LOOPER) {
                continue;
            } else if (cmd == BR_TRANSACTION) {
                if (pos + sizeof(struct binder_transaction_data) > bwr.read_consumed) break;
                struct binder_transaction_data tr;
                memcpy(&tr, rbuf + pos, sizeof(tr));
                pos += sizeof(tr);
                handle_transaction(srv_fd, &tr);
            } else if (cmd == BR_INCREFS || cmd == BR_ACQUIRE ||
                       cmd == BR_RELEASE || cmd == BR_DECREFS) {
                if (pos + sizeof(struct binder_ptr_cookie) > bwr.read_consumed) break;
                struct binder_ptr_cookie pc;
                memcpy(&pc, rbuf + pos, sizeof(pc));
                pos += sizeof(pc);
                binder_ack_node_ref(srv_fd, cmd, &pc);
            } else if (cmd == BR_DEAD_BINDER || cmd == BR_CLEAR_DEATH_NOTIFICATION_DONE) {
                pos += sizeof(binder_uintptr_t);
            } else if (cmd == BR_ERROR) {
                pos += 4u;
            } else {
                log_msg("looper unexpected br cmd=0x%x", cmd);
                break;
            }
        }
    }

    pthread_mutex_lock(&g_mu);
    g_worker_exit = 1;
    pthread_cond_signal(&g_cv_req);
    pthread_mutex_unlock(&g_mu);
    pthread_kill(worker, SIGTERM);
    struct timespec jdl;
    clock_gettime(CLOCK_REALTIME, &jdl);
    jdl.tv_sec += 2;
    if (pthread_timedjoin_np(worker, NULL, &jdl) != 0) {
        pthread_detach(worker);
    }

    munmap(mapped, BINDER_MAP_SIZE);
    close(srv_fd);
    log_msg("exited cleanly");
    return 0;
}
