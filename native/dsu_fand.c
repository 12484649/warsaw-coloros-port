/*
 * dsu_fand.c - Active cooling fan daemon for Redmi K90 Ultra (warsaw) on ColorOS 17 DSU.
 *
 * Controls /sys/devices/platform/soc/soc:xiaomi_fan/target_level (levels 0..4):
 *   0: OFF (0 RPM)
 *   1: 12000 RPM
 *   2: 14000 RPM
 *   3: 16000 RPM
 *   4: 19800 RPM
 *
 * IPC:
 *   - Unix stream socket from init (ANDROID_SOCKET_dsu_fan -> /dev/socket/dsu_fan)
 *   - Commands:
 *       GET
 *       SET auto | SET 0 | SET 1 | SET 2 | SET 3 | SET 4
 *   - Reply (single line):
 *       mode=<auto|0..4> level=<0..4> rpm=<rpm> temp=<XX.X>C sensor=<name>
 *   - Persists mode in /data/misc/dsu_fan/mode across reboots.
 *   - Emergency override: if temp >= 54C, forces level 4 regardless of manual mode.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#define FAN_DIR         "/sys/devices/platform/soc/soc:xiaomi_fan"
#define FAN_TARGET      FAN_DIR "/target_level"
#define FAN_REAL_SPEED  FAN_DIR "/real_speed"
#define FAN_SUPPORT     FAN_DIR "/fan_support"
#define MODE_FILE       "/data/misc/dsu_fan/mode"
#define STATUS_FILE     "/data/misc/dsu_fan/status"
#define THERMAL_DIR     "/sys/class/thermal"

static void klog(const char *msg) {
    int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        dprintf(fd, "<6>dsu_fand: %s\n", msg);
        close(fd);
    }
}

static int read_str(const char *path, char *buf, size_t sz) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t n = read(fd, buf, sz - 1);
    close(fd);
    if (n < 0) return -1;
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' ')) {
        buf[--n] = '\0';
    }
    return 0;
}

static int write_str(const char *path, const char *val) {
    int fd = open(path, O_WRONLY | O_TRUNC | O_CREAT | O_CLOEXEC, 0644);
    if (fd < 0) return -1;
    ssize_t len = (ssize_t)strlen(val);
    ssize_t n = write(fd, val, (size_t)len);
    close(fd);
    return (n == len) ? 0 : -1;
}

static int write_sysfs_int(const char *path, int val) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%d", val);
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t len = (ssize_t)strlen(buf);
    ssize_t n = write(fd, buf, (size_t)len);
    close(fd);
    return (n == len) ? 0 : -1;
}

static int find_thermal_zone(char *out_path, size_t out_sz, char *out_name, size_t name_sz) {
    static const char *preferred[] = {
        "skin-therm",
        "quiet-therm",
        "xo-therm",
        "battery",
        "shell_back",
        "shell_front",
        NULL
    };
    DIR *d = opendir(THERMAL_DIR);
    if (!d) return -1;

    int best_rank = 999;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (strncmp(ent->d_name, "thermal_zone", 12) != 0) continue;
        char tpath[256], type[128];
        snprintf(tpath, sizeof(tpath), "%s/%s/type", THERMAL_DIR, ent->d_name);
        if (read_str(tpath, type, sizeof(type)) != 0) continue;

        for (int r = 0; preferred[r] != NULL; r++) {
            if (strcmp(type, preferred[r]) == 0 && r < best_rank) {
                best_rank = r;
                snprintf(out_path, out_sz, "%s/%s/temp", THERMAL_DIR, ent->d_name);
                snprintf(out_name, name_sz, "%s", type);
                break;
            }
        }
    }
    closedir(d);
    return (best_rank < 999) ? 0 : -1;
}

static int compute_auto_level(int temp_mc, int cur_level) {
    static const int up_th[4]   = { 38000, 42000, 46000, 50000 };
    static const int down_th[4] = { 35000, 39000, 43000, 47000 };

    int lvl = cur_level;
    if (lvl < 0) lvl = 0;
    if (lvl > 4) lvl = 4;

    while (lvl < 4 && temp_mc >= up_th[lvl]) lvl++;
    while (lvl > 0 && temp_mc < down_th[lvl - 1]) lvl--;
    return lvl;
}

static int is_valid_mode(const char *m) {
    if (strcmp(m, "auto") == 0) return 1;
    if (m[0] >= '0' && m[0] <= '4' && m[1] == '\0') return 1;
    return 0;
}

static int get_init_socket(void) {
    const char *env = getenv("ANDROID_SOCKET_dsu_fan");
    if (!env || env[0] == '\0') return -1;
    int fd = atoi(env);
    if (fd < 3) return -1;
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    listen(fd, 8);
    return fd;
}

typedef struct {
    char tz_path[256];
    char tz_name[128];
    int  tz_is_deci;
    char mode[16];
    int  cur_level;
    int  auto_level;
    int  temp_mc;
    char rpm[32];
} fan_state_t;

static void update_fan(fan_state_t *st, char *status_out, size_t status_sz) {
    char tbuf[32] = "0";
    int temp_mc = 30000;
    if (read_str(st->tz_path, tbuf, sizeof(tbuf)) == 0) {
        int raw = atoi(tbuf);
        temp_mc = st->tz_is_deci ? (raw * 100) : raw;
        if (temp_mc > 0 && temp_mc < 150) temp_mc *= 1000;
    }
    st->temp_mc = temp_mc;

    int desired = 0;
    if (st->mode[0] >= '0' && st->mode[0] <= '4' && st->mode[1] == '\0') {
        desired = st->mode[0] - '0';
    } else {
        st->auto_level = compute_auto_level(temp_mc, st->auto_level);
        desired = st->auto_level;
    }

    if (temp_mc >= 54000 && desired < 4) {
        desired = 4;
    }

    if (desired != st->cur_level) {
        char logbuf[256];
        if (write_sysfs_int(FAN_TARGET, desired) == 0) {
            st->cur_level = desired;
            snprintf(logbuf, sizeof(logbuf), "mode=%s temp=%d.%dC -> target_level=%d",
                     st->mode, temp_mc / 1000, (temp_mc % 1000) / 100, st->cur_level);
            klog(logbuf);
        } else {
            snprintf(logbuf, sizeof(logbuf), "write %s=%d failed errno=%d", FAN_TARGET, desired, errno);
            klog(logbuf);
        }
    }

    strcpy(st->rpm, "0");
    read_str(FAN_REAL_SPEED, st->rpm, sizeof(st->rpm));

    snprintf(status_out, status_sz, "mode=%s level=%d rpm=%s temp=%d.%dC sensor=%s\n",
             st->mode, st->cur_level < 0 ? 0 : st->cur_level, st->rpm,
             st->temp_mc / 1000, (st->temp_mc % 1000) / 100, st->tz_name);
    write_str(STATUS_FILE, status_out);
}

static void handle_client(int cfd, fan_state_t *st) {
    struct timeval tv = { 1, 0 };
    setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    char req[64];
    ssize_t n = read(cfd, req, sizeof(req) - 1);
    if (n <= 0) {
        close(cfd);
        return;
    }
    req[n] = '\0';
    while (n > 0 && (req[n - 1] == '\n' || req[n - 1] == '\r' || req[n - 1] == ' ')) {
        req[--n] = '\0';
    }

    if (strcmp(req, "GET_CHG") == 0) {
        static const char *paths[] = {
            "/sys/class/xm_power/charger/charger_common/quick_charge_type",
            "/sys/class/xm_power/charger/charger_common/power_max",
            "/sys/class/xm_power/charger/charger_common/real_type",
            "/sys/class/xm_power/charger/charger_common/apdo_max",
            "/sys/class/qcom-battery/quick_charge_type",
            "/sys/class/qcom-battery/power_max",
            "/sys/class/qcom-battery/real_type",
            NULL
        };
        char out[512];
        size_t pos = 0;
        for (int i = 0; paths[i] && pos < sizeof(out) - 64; i++) {
            char v[64];
            if (read_str(paths[i], v, sizeof(v)) == 0) {
                pos += (size_t)snprintf(out + pos, sizeof(out) - pos, "%s=%s\n", paths[i], v);
            }
        }
        if (pos == 0) {
            DIR *cd = opendir("/sys/class/xm_power/charger");
            if (cd) {
                struct dirent *de;
                while ((de = readdir(cd)) != NULL && pos < sizeof(out) - 64) {
                    if (de->d_name[0] == '.') continue;
                    pos += (size_t)snprintf(out + pos, sizeof(out) - pos, "dir:%s\n", de->d_name);
                }
                closedir(cd);
            } else {
                pos = (size_t)snprintf(out, sizeof(out), "none errno=%d\n", errno);
            }
        }
        (void)!write(cfd, out, pos);
        close(cfd);
        return;
    }

    if (strncmp(req, "SET ", 4) == 0) {
        const char *val = req + 4;
        if (is_valid_mode(val)) {
            snprintf(st->mode, sizeof(st->mode), "%s", val);
            write_str(MODE_FILE, st->mode);
        } else {
            const char *err = "ERR invalid_mode\n";
            (void)!write(cfd, err, strlen(err));
            close(cfd);
            return;
        }
    }

    char status[192];
    update_fan(st, status, sizeof(status));
    (void)!write(cfd, status, strlen(status));
    close(cfd);
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);

    fan_state_t st;
    memset(&st, 0, sizeof(st));
    strcpy(st.tz_path, "/sys/class/power_supply/battery/temp");
    strcpy(st.tz_name, "battery_psy");
    st.tz_is_deci = 1;
    st.cur_level = -1;
    strcpy(st.mode, "auto");

    if (find_thermal_zone(st.tz_path, sizeof(st.tz_path), st.tz_name, sizeof(st.tz_name)) == 0) {
        st.tz_is_deci = 0;
    }

    char saved[32];
    if (read_str(MODE_FILE, saved, sizeof(saved)) == 0 && is_valid_mode(saved)) {
        snprintf(st.mode, sizeof(st.mode), "%s", saved);
    }

    int sfd = get_init_socket();
    char support[32] = "unknown";
    read_str(FAN_SUPPORT, support, sizeof(support));

    char logbuf[256];
    snprintf(logbuf, sizeof(logbuf), "started sensor=%s mode=%s fan_support=%s sock_fd=%d",
             st.tz_name, st.mode, support, sfd);
    klog(logbuf);

    char status[192];
    update_fan(&st, status, sizeof(status));

    while (1) {
        if (sfd >= 0) {
            struct pollfd pfd = { .fd = sfd, .events = POLLIN, .revents = 0 };
            int r = poll(&pfd, 1, 2000);
            if (r > 0 && (pfd.revents & POLLIN)) {
                int cfd;
                while ((cfd = accept4(sfd, NULL, NULL, SOCK_CLOEXEC)) >= 0) {
                    handle_client(cfd, &st);
                }
            } else {
                update_fan(&st, status, sizeof(status));
            }
        } else {
            sleep(2);
            update_fan(&st, status, sizeof(status));
        }
    }
    return 0;
}
