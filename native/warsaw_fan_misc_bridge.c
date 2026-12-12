/*
 * warsaw_fan_misc_bridge.c
 *
 * Minimal static aarch64 C /dev/binder AIDL server implementing
 * vendor.oplus.hardware.misc.IOplusMisc/default (V1, @VintfStability)
 * for ColorOS 17 native Ace 7 Pro DeviceSettings + OplusExSystemService
 * fan control on Redmi K90 Ultra (warsaw), forwarding to dsu_fand via
 * /dev/socket/dsu_fan.
 */
#define _GNU_SOURCE
#define BINDER_IPC_32BIT 0
#include <errno.h>
#include <fcntl.h>
#include <linux/android/binder.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define BINDER_MAP_SIZE   (128 * 1024)
#define SM_ADD_SERVICE_TX 5
#define TX_INITIALIZE     1
#define TX_IS_SUPPORTED   2
#define TX_READ_NODE      3
#define TX_WRITE_NODE     4
#define TX_GET_HASH       16777214
#define TX_GET_VERSION    16777215

#define HEADER_MAGIC_SYST 0x53595354u
#define STABILITY_SYSTEM  0x0c
#define DUMP_FLAG_DEFAULT 8
#define LOCAL_BINDER_PTR  0x0000000012345678ULL
#define LOCAL_COOKIE_PTR  0x0000000087654321ULL

#define FAN_SOCKET_PATH   "/dev/socket/dsu_fan"

static void klog(const char *msg) {
    int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        dprintf(fd, "<6>warsaw_fan_misc_bridge: %s\n", msg);
        close(fd);
    }
}

/* ---- Simple Parcel helpers ---- */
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
    size_t n = strlen(s);
    size_t bytes = (n + 1) * 2;
    size_t padded = (bytes + 3u) & ~3u;
    if (p->pos + 4 + padded > p->cap) return -1;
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
    if (pw_u32(p, 0x80000000u) != 0) return -1;
    if (pw_i32(p, -1) != 0) return -1;
    if (pw_u32(p, HEADER_MAGIC_SYST) != 0) return -1;
    return pw_str16_ascii(p, desc);
}

static int pr_i32(parcel_r_t *p, int32_t *out) {
    if (p->pos + 4 > p->len) return -1;
    memcpy(out, p->buf + p->pos, 4);
    p->pos += 4;
    return 0;
}

static int pr_str16_ascii(parcel_r_t *p, char *out, size_t out_sz) {
    int32_t n = 0;
    if (pr_i32(p, &n) != 0) return -1;
    if (n < 0) {
        if (out_sz > 0) out[0] = '\0';
        return 0;
    }
    size_t bytes = ((size_t)n + 1u) * 2u;
    size_t padded = (bytes + 3u) & ~3u;
    if (p->pos + padded > p->len) return -1;
    size_t k = 0;
    for (int32_t i = 0; i < n; i++) {
        uint8_t lo = p->buf[p->pos + (size_t)i * 2u];
        if (k + 1 < out_sz) out[k++] = (char)lo;
    }
    if (out_sz > 0) out[k] = '\0';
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

/* ---- Talk to dsu_fand via /dev/socket/dsu_fan ---- */
static int send_fand_cmd(const char *cmd, char *reply, size_t reply_sz) {
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", FAN_SOCKET_PATH);

    struct timeval tv = { 1, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    ssize_t len = (ssize_t)strlen(cmd);
    if (write(fd, cmd, (size_t)len) != len) {
        close(fd);
        return -1;
    }
    if (reply && reply_sz > 0) {
        ssize_t n = read(fd, reply, reply_sz - 1);
        reply[n > 0 ? n : 0] = '\0';
    }
    close(fd);
    return 0;
}

/* ---- Fan state ---- */
static int  g_fan_on = 0;
static int  g_native_level = 0; /* 0..20 */
static char g_check_period[32] = "2000";

static void handle_read_node(int32_t node, char *out, size_t out_sz) {
    if (node == 401) {
        snprintf(out, out_sz, "%d", g_fan_on ? 1 : 0);
    } else if (node == 403) {
        snprintf(out, out_sz, "%d", g_native_level);
    } else if (node == 404) {
        snprintf(out, out_sz, "unknown");
    } else if (node == 405) {
        snprintf(out, out_sz, "%s", g_check_period);
    } else if (node == 407) {
        char rep[128] = {0};
        if (send_fand_cmd("GET\n", rep, sizeof(rep)) == 0 && rep[0] != '\0') {
            snprintf(out, out_sz, "1");
        } else {
            snprintf(out, out_sz, "1");
        }
    } else {
        out[0] = '\0';
    }
}

static int32_t handle_write_node(int32_t node, const char *val) {
    char cmd[32];
    char rep[128];
    char logbuf[160];

    if (node == 401) {
        int on = atoi(val);
        g_fan_on = (on != 0) ? 1 : 0;
        if (!g_fan_on) {
            send_fand_cmd("SET 0\n", rep, sizeof(rep));
        } else {
            int wl = g_native_level > 0 ? ((g_native_level + 4) / 5) : 2;
            if (wl < 1) wl = 1;
            if (wl > 4) wl = 4;
            snprintf(cmd, sizeof(cmd), "SET %d\n", wl);
            send_fand_cmd(cmd, rep, sizeof(rep));
        }
        snprintf(logbuf, sizeof(logbuf), "write node=401 val=%s -> fan_on=%d", val, g_fan_on);
        klog(logbuf);
        return 0;
    } else if (node == 403) {
        int lvl = atoi(val);
        if (lvl <= 0) {
            g_native_level = 0;
            g_fan_on = 0;
            send_fand_cmd("SET 0\n", rep, sizeof(rep));
        } else {
            if (lvl > 20) lvl = 20;
            g_native_level = lvl;
            g_fan_on = 1;
            int wl = (lvl + 4) / 5;
            if (wl < 1) wl = 1;
            if (wl > 4) wl = 4;
            snprintf(cmd, sizeof(cmd), "SET %d\n", wl);
            send_fand_cmd(cmd, rep, sizeof(rep));
        }
        snprintf(logbuf, sizeof(logbuf), "write node=403 val=%s -> native=%d", val, g_native_level);
        klog(logbuf);
        return 0;
    } else if (node == 405) {
        snprintf(g_check_period, sizeof(g_check_period), "%s", val);
        return 0;
    }
    return 0;
}

/* ---- Binder low-level helpers ---- */
static void binder_free_buffer(int bfd, binder_uintptr_t ptr) {
    struct {
        uint32_t cmd;
        binder_uintptr_t ptr;
    } __attribute__((packed)) msg;
    msg.cmd = BC_FREE_BUFFER;
    msg.ptr = ptr;
    struct binder_write_read bwr;
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&msg;
    bwr.write_size = sizeof(msg);
    ioctl(bfd, BINDER_WRITE_READ, &bwr);
}

static void binder_send_reply(int bfd, const uint8_t *data, size_t len) {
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

    struct binder_write_read bwr;
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&msg;
    bwr.write_size = sizeof(msg);
    ioctl(bfd, BINDER_WRITE_READ, &bwr);
}

static int register_service(int bfd, const char *svc_name) {
    uint8_t pbuf[512];
    parcel_w_t pw;
    pw_init(&pw, pbuf, sizeof(pbuf));

    pw_interface_token(&pw, "android.os.IServiceManager");
    pw_str16_ascii(&pw, svc_name);

    binder_size_t obj_off = pw.pos;
    struct flat_binder_object obj;
    memset(&obj, 0, sizeof(obj));
    obj.hdr.type = BINDER_TYPE_BINDER;
    obj.flags = 0x113; /* FLAT_BINDER_FLAG_ACCEPTS_FDS | priority 19 */
    obj.binder = LOCAL_BINDER_PTR;
    obj.cookie = LOCAL_COOKIE_PTR;
    memcpy(pw.buf + pw.pos, &obj, sizeof(obj));
    pw.pos += sizeof(obj);

    pw_i32(&pw, STABILITY_SYSTEM);
    pw_i32(&pw, 0); /* allowIsolated */
    pw_i32(&pw, DUMP_FLAG_DEFAULT);

    struct {
        uint32_t cmd;
        struct binder_transaction_data tr;
    } __attribute__((packed)) tx;
    memset(&tx, 0, sizeof(tx));
    tx.cmd = BC_TRANSACTION;
    tx.tr.target.handle = 0;
    tx.tr.code = SM_ADD_SERVICE_TX;
    tx.tr.flags = 0;
    tx.tr.data_size = pw.pos;
    tx.tr.offsets_size = sizeof(obj_off);
    tx.tr.data.ptr.buffer = (binder_uintptr_t)pbuf;
    tx.tr.data.ptr.offsets = (binder_uintptr_t)&obj_off;

    uint8_t rbuf[1024];
    struct binder_write_read bwr;
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&tx;
    bwr.write_size = sizeof(tx);
    bwr.read_buffer = (binder_uintptr_t)rbuf;
    bwr.read_size = sizeof(rbuf);

    for (int iter = 0; iter < 16; iter++) {
        if (ioctl(bfd, BINDER_WRITE_READ, &bwr) < 0) return -1;
        bwr.write_size = 0;
        bwr.write_consumed = 0;

        size_t pos = 0;
        while (pos < bwr.read_consumed) {
            uint32_t cmd;
            memcpy(&cmd, rbuf + pos, 4);
            pos += 4;
            if (cmd == BR_NOOP || cmd == BR_TRANSACTION_COMPLETE) {
                continue;
            } else if (cmd == BR_REPLY) {
                struct binder_transaction_data tr;
                memcpy(&tr, rbuf + pos, sizeof(tr));
                pos += sizeof(tr);
                int32_t status = -999;
                if (tr.data_size >= 4) {
                    memcpy(&status, (const void *)tr.data.ptr.buffer, 4);
                }
                binder_free_buffer(bfd, tr.data.ptr.buffer);
                char logbuf[128];
                snprintf(logbuf, sizeof(logbuf), "addService(%s) reply status=%d size=%llu flags=0x%x",
                         svc_name, status, (unsigned long long)tr.data_size, tr.flags);
                klog(logbuf);
                return (status == 0) ? 0 : -1;
            } else if (cmd == BR_INCREFS || cmd == BR_ACQUIRE || cmd == BR_RELEASE || cmd == BR_DECREFS) {
                struct binder_ptr_cookie pc;
                memcpy(&pc, rbuf + pos, sizeof(pc));
                pos += sizeof(pc);
                if (cmd == BR_INCREFS || cmd == BR_ACQUIRE) {
                    struct { uint32_t c; struct binder_ptr_cookie pc; } __attribute__((packed)) ack;
                    ack.c = (cmd == BR_INCREFS) ? BC_INCREFS_DONE : BC_ACQUIRE_DONE;
                    ack.pc = pc;
                    struct binder_write_read w2 = {0};
                    w2.write_buffer = (binder_uintptr_t)&ack;
                    w2.write_size = sizeof(ack);
                    ioctl(bfd, BINDER_WRITE_READ, &w2);
                }
            } else if (cmd == BR_FAILED_REPLY || cmd == BR_DEAD_REPLY) {
                klog("addService failed/dead reply");
                return -1;
            } else {
                break;
            }
        }
        bwr.read_consumed = 0;
    }
    return -1;
}

static void handle_transaction(int bfd, const struct binder_transaction_data *tr) {
    parcel_r_t pr = { (const uint8_t *)tr->data.ptr.buffer, (size_t)tr->data_size, 0 };
    uint8_t rbuf[512];
    parcel_w_t pw;
    pw_init(&pw, rbuf, sizeof(rbuf));

    char desc[128] = {0};
    if (tr->code == TX_GET_VERSION) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, 1);
    } else if (tr->code == TX_GET_HASH) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_str16_ascii(&pw, "notfrozen");
    } else if (tr->code == TX_INITIALIZE) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, 0);
    } else if (tr->code == TX_IS_SUPPORTED) {
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pw_i32(&pw, 0);
        pw_i32(&pw, 1);
    } else if (tr->code == TX_READ_NODE) {
        int32_t dev_id = 0, node_flag = 0;
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pr_i32(&pr, &dev_id);
        pr_i32(&pr, &node_flag);
        char val[64] = {0};
        handle_read_node(node_flag, val, sizeof(val));
        pw_i32(&pw, 0);
        pw_str16_ascii(&pw, val);
    } else if (tr->code == TX_WRITE_NODE) {
        int32_t dev_id = 0, node_flag = 0;
        char info[64] = {0};
        pr_skip_interface_token(&pr, desc, sizeof(desc));
        pr_i32(&pr, &dev_id);
        pr_i32(&pr, &node_flag);
        pr_str16_ascii(&pr, info, sizeof(info));
        int32_t rc = handle_write_node(node_flag, info);
        pw_i32(&pw, 0);
        pw_i32(&pw, rc);
    } else {
        pw_i32(&pw, 0);
        pw_i32(&pw, 0);
    }

    if (!(tr->flags & TF_ONE_WAY)) {
        binder_send_reply(bfd, pw.buf, pw.pos);
    }
    binder_free_buffer(bfd, tr->data.ptr.buffer);
}

int main(void) {
    int bfd = open("/dev/binder", O_RDWR | O_CLOEXEC);
    if (bfd < 0) {
        klog("open /dev/binder failed");
        return 1;
    }

    struct binder_version ver = {0};
    if (ioctl(bfd, BINDER_VERSION, &ver) < 0 || ver.protocol_version != 8) {
        klog("unexpected binder protocol version");
        return 1;
    }

    void *mapped = mmap(NULL, BINDER_MAP_SIZE, PROT_READ, MAP_PRIVATE, bfd, 0);
    if (mapped == MAP_FAILED) {
        klog("mmap /dev/binder failed");
        return 1;
    }

    uint32_t max_threads = 0;
    ioctl(bfd, BINDER_SET_MAX_THREADS, &max_threads);

    for (int attempt = 0; attempt < 20; attempt++) {
        if (register_service(bfd, "vendor.oplus.hardware.misc.IOplusMisc/default") == 0) {
            break;
        }
        sleep(1);
    }

    uint32_t enter = BC_ENTER_LOOPER;
    struct binder_write_read bwr;
    uint8_t rbuf[2048];
    memset(&bwr, 0, sizeof(bwr));
    bwr.write_buffer = (binder_uintptr_t)&enter;
    bwr.write_size = sizeof(enter);

    while (1) {
        bwr.read_buffer = (binder_uintptr_t)rbuf;
        bwr.read_size = sizeof(rbuf);
        bwr.read_consumed = 0;
        if (ioctl(bfd, BINDER_WRITE_READ, &bwr) < 0) {
            if (errno == EINTR) continue;
            break;
        }
        bwr.write_size = 0;
        bwr.write_consumed = 0;

        size_t pos = 0;
        while (pos < bwr.read_consumed) {
            uint32_t cmd;
            memcpy(&cmd, rbuf + pos, 4);
            pos += 4;
            if (cmd == BR_NOOP || cmd == BR_TRANSACTION_COMPLETE || cmd == BR_SPAWN_LOOPER) {
                continue;
            } else if (cmd == BR_TRANSACTION) {
                struct binder_transaction_data tr;
                memcpy(&tr, rbuf + pos, sizeof(tr));
                pos += sizeof(tr);
                handle_transaction(bfd, &tr);
            } else if (cmd == BR_INCREFS || cmd == BR_ACQUIRE || cmd == BR_RELEASE || cmd == BR_DECREFS) {
                struct binder_ptr_cookie pc;
                memcpy(&pc, rbuf + pos, sizeof(pc));
                pos += sizeof(pc);
                if (cmd == BR_INCREFS || cmd == BR_ACQUIRE) {
                    struct { uint32_t c; struct binder_ptr_cookie pc; } __attribute__((packed)) ack;
                    ack.c = (cmd == BR_INCREFS) ? BC_INCREFS_DONE : BC_ACQUIRE_DONE;
                    ack.pc = pc;
                    struct binder_write_read w2 = {0};
                    w2.write_buffer = (binder_uintptr_t)&ack;
                    w2.write_size = sizeof(ack);
                    ioctl(bfd, BINDER_WRITE_READ, &w2);
                }
            } else if (cmd == BR_DEAD_BINDER || cmd == BR_CLEAR_DEATH_NOTIFICATION_DONE) {
                pos += sizeof(binder_uintptr_t);
            } else if (cmd == BR_ERROR) {
                pos += 4;
            } else {
                break;
            }
        }
    }
    return 0;
}
