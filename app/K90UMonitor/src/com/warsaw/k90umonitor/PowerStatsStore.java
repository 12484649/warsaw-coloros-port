package com.warsaw.k90umonitor;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class PowerStatsStore {
    public static final String PKG_SCREEN_OFF = "__SCREEN_OFF__";
    public static final String PKG_UNKNOWN = "__UNKNOWN__";

    public static final class AppStat {
        public String pkg;
        public String label;
        public long fgSec;
        public double fgMah;
        public double fgMwh;
        public double fgPowerSumW;
        public long fgSamples;
        public float peakPowerW;
        public float maxTempC;
        public long bgSec;
        public double bgEstMah;
        public long bgWakeCount;
        public long lastSeenMs;

        public double avgFgPowerW() {
            return fgSamples > 0 ? (fgPowerSumW / fgSamples) : 0.0;
        }

        public double totalMah() {
            return fgMah + bgEstMah;
        }
    }

    public static final class Summary {
        public long sessionStartMs;
        public long screenOnSec;
        public double screenOnMah;
        public double screenOnMwh;
        public long screenOffSec;
        public double screenOffMah;
        public double screenOffMwh;
        public double screenOffCurrentSumMa;
        public long screenOffSamples;

        public double screenOnAvgW() {
            return screenOnSec > 0 ? (screenOnMwh * 3.6 / screenOnSec) : 0.0;
        }

        public double screenOffAvgW() {
            return screenOffSec > 0 ? (screenOffMwh * 3.6 / screenOffSec) : 0.0;
        }

        public double screenOffAvgMa() {
            return screenOffSamples > 0 ? (screenOffCurrentSumMa / screenOffSamples) : 0.0;
        }
    }

    private static PowerStatsStore instance;

    private final Context appCtx;
    private final Map<String, AppStat> stats = new HashMap<String, AppStat>();
    private final Map<String, String> labelCache = new HashMap<String, String>();
    private final LinkedList<String> recentTimeline = new LinkedList<String>();
    private final Summary summary = new Summary();
    private final SimpleDateFormat timeFmt = new SimpleDateFormat("HH:mm:ss", Locale.US);
    private final SimpleDateFormat fullFmt = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US);

    private PowerStatsStore(Context ctx) {
        this.appCtx = ctx.getApplicationContext();
        this.summary.sessionStartMs = System.currentTimeMillis();
        loadFromDisk();
    }

    public static synchronized PowerStatsStore get(Context ctx) {
        if (instance == null) {
            instance = new PowerStatsStore(ctx);
        }
        return instance;
    }

    public File getDataDir() {
        File ext = appCtx.getExternalFilesDir(null);
        if (ext != null) {
            if (!ext.exists()) ext.mkdirs();
            return ext;
        }
        return appCtx.getFilesDir();
    }

    public File getTimelineFile() {
        return new File(getDataDir(), "power_timeline.csv");
    }

    private File getStatsFile() {
        return new File(getDataDir(), "power_stats.tsv");
    }

    public String resolveLabel(String pkg) {
        if (PKG_SCREEN_OFF.equals(pkg)) return "息屏待机";
        if (PKG_UNKNOWN.equals(pkg) || pkg == null || pkg.length() == 0) return "系统/未知前台";
        synchronized (labelCache) {
            String cached = labelCache.get(pkg);
            if (cached != null) return cached;
        }
        String label = pkg;
        try {
            PackageManager pm = appCtx.getPackageManager();
            ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
            CharSequence cs = pm.getApplicationLabel(ai);
            if (cs != null && cs.length() > 0) {
                label = cs.toString().replace('\t', ' ').replace('\n', ' ');
            }
        } catch (Throwable ignored) {}
        synchronized (labelCache) {
            labelCache.put(pkg, label);
        }
        return label;
    }

    public synchronized void recordSample(
            long nowMs,
            int dtSec,
            boolean screenOn,
            String fgPkg,
            MetricsReader.Snapshot snap,
            List<String> activeBgPkgs) {
        if (dtSec <= 0) dtSec = 2;
        if (summary.sessionStartMs <= 0) summary.sessionStartMs = nowMs;

        boolean discharging = !"充电中".equals(snap.chargeState) && !"已充满".equals(snap.chargeState);
        double absMa = Math.abs(snap.currentMa);
        double powerW = snap.powerW;
        double dMah = discharging ? (absMa * dtSec / 3600.0) : 0.0;
        double dMwh = discharging ? (powerW * 1000.0 * dtSec / 3600.0) : 0.0;

        String targetPkg = screenOn ? ((fgPkg != null && fgPkg.length() > 0) ? fgPkg : PKG_UNKNOWN) : PKG_SCREEN_OFF;

        if (screenOn) {
            summary.screenOnSec += dtSec;
            summary.screenOnMah += dMah;
            summary.screenOnMwh += dMwh;
        } else {
            summary.screenOffSec += dtSec;
            summary.screenOffMah += dMah;
            summary.screenOffMwh += dMwh;
            if (discharging) {
                summary.screenOffCurrentSumMa += absMa;
                summary.screenOffSamples++;
            }
        }

        AppStat st = getOrCreate(targetPkg);
        st.fgSec += dtSec;
        st.fgMah += dMah;
        st.fgMwh += dMwh;
        if (discharging) {
            st.fgPowerSumW += powerW;
            st.fgSamples++;
            if (powerW > st.peakPowerW) st.peakPowerW = (float) powerW;
        }
        if (snap.tempC > st.maxTempC) st.maxTempC = snap.tempC;
        st.lastSeenMs = nowMs;

        // Attribute background active services (both screen-on & screen-off!)
        if (activeBgPkgs != null && !activeBgPkgs.isEmpty()) {
            // When screen is off and discharging, estimate background share above 0.15W baseline
            double bgShareMah = 0.0;
            if (!screenOn && discharging && powerW > 0.15) {
                double excessRatio = Math.max(0.0, (powerW - 0.15) / powerW);
                bgShareMah = (dMah * excessRatio) / activeBgPkgs.size();
            } else if (screenOn && discharging && activeBgPkgs.size() > 0) {
                // Minor 12% background overhead attribution when active FGS runs behind foreground app
                bgShareMah = (dMah * 0.12) / activeBgPkgs.size();
            }
            for (String bpkg : activeBgPkgs) {
                if (bpkg == null || bpkg.length() == 0 || bpkg.equals(targetPkg)) continue;
                AppStat bst = getOrCreate(bpkg);
                bst.bgSec += dtSec;
                bst.bgEstMah += bgShareMah;
                if (snap.tempC > bst.maxTempC) bst.maxTempC = snap.tempC;
                bst.lastSeenMs = nowMs;
            }
        }

        String bgJoined = joinShort(activeBgPkgs, 3);
        String line = timeFmt.format(new Date(nowMs))
                + (screenOn ? " [亮]" : " [息]")
                + " " + MetricsReader.fmt1((float) powerW) + "W"
                + " " + Math.round(snap.currentMa) + "mA"
                + " " + MetricsReader.fmt1(snap.tempC) + "°C"
                + " " + snap.level + "% "
                + st.label
                + (bgJoined.length() > 0 ? (" (后:" + bgJoined + ")") : "");
        recentTimeline.addFirst(line);
        while (recentTimeline.size() > 40) recentTimeline.removeLast();

        appendCsv(nowMs, screenOn, targetPkg, st.label, snap, bgJoined);
    }

    public synchronized void recordBgWake(String pkg, long deltaSec, long nowMs) {
        if (pkg == null || pkg.length() == 0) return;
        AppStat st = getOrCreate(pkg);
        if (deltaSec > 0) st.bgSec += deltaSec;
        st.bgWakeCount++;
        st.lastSeenMs = nowMs;
    }

    private AppStat getOrCreate(String pkg) {
        AppStat st = stats.get(pkg);
        if (st == null) {
            st = new AppStat();
            st.pkg = pkg;
            st.label = resolveLabel(pkg);
            stats.put(pkg, st);
        }
        return st;
    }

    private String joinShort(List<String> pkgs, int max) {
        if (pkgs == null || pkgs.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        int c = 0;
        for (String p : pkgs) {
            if (c >= max) break;
            if (sb.length() > 0) sb.append(",");
            sb.append(resolveLabel(p));
            c++;
        }
        return sb.toString();
    }

    private void appendCsv(long nowMs, boolean screenOn, String pkg, String label,
                           MetricsReader.Snapshot s, String bgJoined) {
        File f = getTimelineFile();
        try {
            if (f.exists() && f.length() > 20L * 1024L * 1024L) {
                File prev = new File(getDataDir(), "power_timeline.prev.csv");
                if (prev.exists()) prev.delete();
                f.renameTo(prev);
            }
            boolean writeHeader = !f.exists() || f.length() == 0;
            BufferedWriter bw = new BufferedWriter(
                    new OutputStreamWriter(new FileOutputStream(f, true), StandardCharsets.UTF_8));
            try {
                if (writeHeader) {
                    bw.write("time,screen,pkg,app_name,power_w,current_ma,voltage_v,temp_c,level_pct,charge_state,fan,bg_active\n");
                }
                bw.write(fullFmt.format(new Date(nowMs)) + ","
                        + (screenOn ? "ON" : "OFF") + ","
                        + safeCsv(pkg) + ","
                        + safeCsv(label) + ","
                        + String.format(Locale.US, "%.2f", s.powerW) + ","
                        + Math.round(s.currentMa) + ","
                        + String.format(Locale.US, "%.3f", s.voltageV) + ","
                        + String.format(Locale.US, "%.1f", s.tempC) + ","
                        + s.level + ","
                        + safeCsv(s.chargeState) + ","
                        + safeCsv(s.fanShort) + ","
                        + safeCsv(bgJoined) + "\n");
            } finally {
                bw.close();
            }
        } catch (Throwable ignored) {}
    }

    private static String safeCsv(String s) {
        if (s == null) return "";
        return s.replace(',', ' ').replace('\n', ' ').replace('\r', ' ');
    }

    public synchronized void saveToDisk() {
        File target = getStatsFile();
        File tmp = new File(getDataDir(), "power_stats.tsv.tmp");
        try {
            BufferedWriter bw = new BufferedWriter(
                    new OutputStreamWriter(new FileOutputStream(tmp, false), StandardCharsets.UTF_8));
            try {
                bw.write("SUM\t" + summary.sessionStartMs + "\t"
                        + summary.screenOnSec + "\t" + summary.screenOnMah + "\t" + summary.screenOnMwh + "\t"
                        + summary.screenOffSec + "\t" + summary.screenOffMah + "\t" + summary.screenOffMwh + "\t"
                        + summary.screenOffCurrentSumMa + "\t" + summary.screenOffSamples + "\n");
                for (AppStat st : stats.values()) {
                    bw.write("APP\t" + st.pkg + "\t" + st.label + "\t"
                            + st.fgSec + "\t" + st.fgMah + "\t" + st.fgMwh + "\t"
                            + st.fgPowerSumW + "\t" + st.fgSamples + "\t"
                            + st.peakPowerW + "\t" + st.maxTempC + "\t"
                            + st.bgSec + "\t" + st.bgEstMah + "\t" + st.bgWakeCount + "\t"
                            + st.lastSeenMs + "\n");
                }
            } finally {
                bw.close();
            }
            if (target.exists()) target.delete();
            tmp.renameTo(target);
        } catch (Throwable ignored) {}
    }

    private synchronized void loadFromDisk() {
        File f = getStatsFile();
        if (!f.exists()) return;
        try {
            BufferedReader br = new BufferedReader(
                    new InputStreamReader(new FileInputStream(f), StandardCharsets.UTF_8));
            try {
                String line;
                while ((line = br.readLine()) != null) {
                    String[] p = line.split("\t", -1);
                    if (p.length >= 10 && "SUM".equals(p[0])) {
                        summary.sessionStartMs = Long.parseLong(p[1]);
                        summary.screenOnSec = Long.parseLong(p[2]);
                        summary.screenOnMah = Double.parseDouble(p[3]);
                        summary.screenOnMwh = Double.parseDouble(p[4]);
                        summary.screenOffSec = Long.parseLong(p[5]);
                        summary.screenOffMah = Double.parseDouble(p[6]);
                        summary.screenOffMwh = Double.parseDouble(p[7]);
                        summary.screenOffCurrentSumMa = Double.parseDouble(p[8]);
                        summary.screenOffSamples = Long.parseLong(p[9]);
                    } else if (p.length >= 14 && "APP".equals(p[0])) {
                        AppStat st = new AppStat();
                        st.pkg = p[1];
                        st.label = p[2];
                        st.fgSec = Long.parseLong(p[3]);
                        st.fgMah = Double.parseDouble(p[4]);
                        st.fgMwh = Double.parseDouble(p[5]);
                        st.fgPowerSumW = Double.parseDouble(p[6]);
                        st.fgSamples = Long.parseLong(p[7]);
                        st.peakPowerW = Float.parseFloat(p[8]);
                        st.maxTempC = Float.parseFloat(p[9]);
                        st.bgSec = Long.parseLong(p[10]);
                        st.bgEstMah = Double.parseDouble(p[11]);
                        st.bgWakeCount = Long.parseLong(p[12]);
                        st.lastSeenMs = Long.parseLong(p[13]);
                        stats.put(st.pkg, st);
                    }
                }
            } finally {
                br.close();
            }
        } catch (Throwable ignored) {}
    }

    public synchronized void clearAll() {
        stats.clear();
        recentTimeline.clear();
        summary.sessionStartMs = System.currentTimeMillis();
        summary.screenOnSec = 0;
        summary.screenOnMah = 0;
        summary.screenOnMwh = 0;
        summary.screenOffSec = 0;
        summary.screenOffMah = 0;
        summary.screenOffMwh = 0;
        summary.screenOffCurrentSumMa = 0;
        summary.screenOffSamples = 0;
        File sf = getStatsFile();
        if (sf.exists()) sf.delete();
        File tf = getTimelineFile();
        if (tf.exists()) tf.delete();
    }

    public synchronized Summary getSummaryCopy() {
        Summary c = new Summary();
        c.sessionStartMs = summary.sessionStartMs;
        c.screenOnSec = summary.screenOnSec;
        c.screenOnMah = summary.screenOnMah;
        c.screenOnMwh = summary.screenOnMwh;
        c.screenOffSec = summary.screenOffSec;
        c.screenOffMah = summary.screenOffMah;
        c.screenOffMwh = summary.screenOffMwh;
        c.screenOffCurrentSumMa = summary.screenOffCurrentSumMa;
        c.screenOffSamples = summary.screenOffSamples;
        return c;
    }

    // sortMode: 0=totalMah, 1=avgPowerW, 2=bgSec
    public synchronized List<AppStat> getSortedStats(final int sortMode) {
        List<AppStat> list = new ArrayList<AppStat>(stats.values());
        Collections.sort(list, new Comparator<AppStat>() {
            @Override
            public int compare(AppStat a, AppStat b) {
                if (sortMode == 1) {
                    return Double.compare(b.avgFgPowerW(), a.avgFgPowerW());
                } else if (sortMode == 2) {
                    int c = Long.compare(b.bgSec, a.bgSec);
                    if (c != 0) return c;
                    return Double.compare(b.bgEstMah, a.bgEstMah);
                } else {
                    int c = Double.compare(b.totalMah(), a.totalMah());
                    if (c != 0) return c;
                    return Long.compare(b.fgSec + b.bgSec, a.fgSec + a.bgSec);
                }
            }
        });
        return list;
    }

    public synchronized List<String> getRecentTimeline() {
        return new ArrayList<String>(recentTimeline);
    }

    public static String fmtDuration(long sec) {
        if (sec < 60) return sec + "秒";
        long m = sec / 60;
        long s = sec % 60;
        if (m < 60) return m + "分" + s + "秒";
        long h = m / 60;
        m = m % 60;
        return h + "时" + m + "分";
    }
}
