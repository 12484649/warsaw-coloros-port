/*
 * MuneotOS V1.6.3 - Safe no-op stub for /system_ext/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so
 * Silences 3-second "OplusNetd: oplusnetd fail to dlopen OPLUS_NETD in parseCmd" log spam
 * when NetworkAssistSys.opex is not mounted (missing oplus avbkey on Xiaomi warsaw vendor),
 * without invoking Oplus-specific eBPF maps that do not exist in Xiaomi's kernel.
 */
__attribute__((visibility("default")))
int initIptableRestore(void *a, void *b, void *c) {
    (void)a; (void)b; (void)c;
    return 0;
}

__attribute__((visibility("default")))
int dispatch_cmd(const void *cmd, const void *args, void *reply) {
    (void)cmd; (void)args; (void)reply;
    return 0;
}

__attribute__((visibility("default")))
int dump_cmd(int fd, const void *args) {
    (void)fd; (void)args;
    return 0;
}
