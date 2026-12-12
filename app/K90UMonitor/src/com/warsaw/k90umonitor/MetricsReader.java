package com.warsaw.k90umonitor;

import android.app.ActivityManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.BatteryManager;
import android.os.Build;
import java.io.BufferedReader;
import java.io.FileReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

public final class MetricsReader {
    public static final class Snapshot {
        public String model = Build.MODEL;
        public String device = Build.DEVICE;
        public int level = 0;
        public float tempC = 0f;
        public float voltageV = 0f;
        public float currentMa = 0f;
        public float powerW = 0f;
        public String chargeState = "未知";
        public long memUsedMb = 0;
        public long memTotalMb = 0;
        public String cpuFreqs = "";
        public String fanStatus = "未连接风扇服务";
        public String fanShort = "--";
    }

    public static Snapshot read(Context ctx) {
        Snapshot s = new Snapshot();

        IntentFilter ifilter = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
        Intent batt = ctx.registerReceiver(null, ifilter);
        if (batt != null) {
            int lvl = batt.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
            int scale = batt.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
            if (lvl >= 0 && scale > 0) s.level = (lvl * 100) / scale;
            s.tempC = batt.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0f;
            s.voltageV = batt.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) / 1000.0f;
            int status = batt.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
            if (status == BatteryManager.BATTERY_STATUS_CHARGING) s.chargeState = "充电中";
            else if (status == BatteryManager.BATTERY_STATUS_FULL) s.chargeState = "已充满";
            else s.chargeState = "放电中";
        }

        BatteryManager bm = (BatteryManager) ctx.getSystemService(Context.BATTERY_SERVICE);
        if (bm != null) {
            long ua = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW);
            if (Math.abs(ua) > 10000) {
                s.currentMa = ua / 1000.0f;
            } else {
                s.currentMa = ua;
            }
            s.powerW = Math.abs(s.currentMa) * s.voltageV / 1000.0f;
        }

        ActivityManager am = (ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
        if (am != null) {
            ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
            am.getMemoryInfo(mi);
            s.memTotalMb = mi.totalMem / (1024L * 1024L);
            s.memUsedMb = (mi.totalMem - mi.availMem) / (1024L * 1024L);
        }

        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 8; i++) {
            String f = readLine("/sys/devices/system/cpu/cpu" + i + "/cpufreq/scaling_cur_freq");
            if (f != null && f.length() > 0) {
                try {
                    int mhz = Integer.parseInt(f.trim()) / 1000;
                    if (sb.length() > 0) sb.append("  ");
                    sb.append("C").append(i).append(":").append(mhz);
                    if (i == 3) sb.append("\n");
                } catch (Exception ignored) {}
            }
        }
        s.cpuFreqs = sb.length() > 0 ? sb.toString() : "内核受限不可读";

        String fan = queryFan("GET\n");
        if (fan != null && fan.length() > 0) {
            s.fanStatus = fan;
            String mode = "", lvl = "", temp = "";
            for (String p : fan.split("\\s+")) {
                if (p.startsWith("mode=")) mode = p.substring(5);
                else if (p.startsWith("level=")) lvl = p.substring(6);
                else if (p.startsWith("temp=")) temp = p.substring(5);
            }
            s.fanShort = ("auto".equals(mode) ? ("自动" + lvl + "档") : (lvl + "档")) + " " + temp;
        }
        return s;
    }

    public static String queryFan(String cmd) {
        LocalSocket sock = new LocalSocket();
        try {
            sock.connect(new LocalSocketAddress("dsu_fan", LocalSocketAddress.Namespace.RESERVED));
            sock.setSoTimeout(800);
            OutputStream os = sock.getOutputStream();
            os.write(cmd.getBytes(StandardCharsets.UTF_8));
            os.flush();
            BufferedReader br = new BufferedReader(
                    new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
            String line = br.readLine();
            return line != null ? line.trim() : null;
        } catch (Exception e) {
            return null;
        } finally {
            try { sock.close(); } catch (Exception ignored) {}
        }
    }

    private static String readLine(String path) {
        BufferedReader br = null;
        try {
            br = new BufferedReader(new FileReader(path));
            return br.readLine();
        } catch (Exception e) {
            return null;
        } finally {
            if (br != null) {
                try { br.close(); } catch (Exception ignored) {}
            }
        }
    }

    public static String fmt1(float v) {
        return String.format(Locale.US, "%.1f", v);
    }
}
