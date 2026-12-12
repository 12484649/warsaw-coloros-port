package com.warsaw.k90umonitor;

import android.app.AppOpsManager;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.app.usage.UsageEvents;
import android.app.usage.UsageStats;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;
import android.os.Process;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

public class PowerMonitorService extends Service {
    public static final String PREF_NAME = "k90u_monitor_prefs";
    public static final String KEY_BG_ENABLED = "bg_monitor_enabled";

    private static final String CHANNEL_ID = "k90u_power_monitor";
    private static final int NOTIF_ID = 1001;
    private static final int SAMPLE_INTERVAL_SEC = 2;

    public static volatile boolean running = false;
    public static volatile MetricsReader.Snapshot latestSnapshot = null;
    public static volatile String latestFgPkg = PowerStatsStore.PKG_UNKNOWN;
    public static volatile String latestFgLabel = "监测中";
    public static volatile boolean latestScreenOn = true;

    private ScheduledExecutorService scheduler;
    private PowerManager.WakeLock wakeLock;
    private PowerManager pm;
    private UsageStatsManager usm;
    private NotificationManager nm;
    private PowerStatsStore store;

    private long lastEventQueryMs = 0L;
    private long lastTickMs = 0L;
    private int tickCount = 0;

    private String currentFgPkg = PowerStatsStore.PKG_UNKNOWN;
    private final Set<String> activeFgsPkgs = new HashSet<String>();
    private final Map<String, Long> lastFgsTimeMap = new HashMap<String, Long>();

    public static boolean hasUsagePermission(Context ctx) {
        try {
            AppOpsManager aom = (AppOpsManager) ctx.getSystemService(Context.APP_OPS_SERVICE);
            if (aom == null) return false;
            int mode = aom.checkOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS,
                    Process.myUid(),
                    ctx.getPackageName());
            return mode == AppOpsManager.MODE_ALLOWED;
        } catch (Throwable t) {
            return false;
        }
    }

    public static void startSelf(Context ctx) {
        SharedPreferences sp = ctx.getSharedPreferences(PREF_NAME, MODE_PRIVATE);
        sp.edit().putBoolean(KEY_BG_ENABLED, true).apply();
        Intent i = new Intent(ctx, PowerMonitorService.class);
        if (Build.VERSION.SDK_INT >= 26) {
            try {
                Method m = Context.class.getMethod("startForegroundService", Intent.class);
                m.invoke(ctx, i);
                return;
            } catch (Throwable ignored) {}
        }
        ctx.startService(i);
    }

    public static void stopSelfService(Context ctx) {
        SharedPreferences sp = ctx.getSharedPreferences(PREF_NAME, MODE_PRIVATE);
        sp.edit().putBoolean(KEY_BG_ENABLED, false).apply();
        ctx.stopService(new Intent(ctx, PowerMonitorService.class));
    }

    @Override
    public void onCreate() {
        super.onCreate();
        running = true;
        store = PowerStatsStore.get(this);
        pm = (PowerManager) getSystemService(POWER_SERVICE);
        usm = (UsageStatsManager) getSystemService(USAGE_STATS_SERVICE);
        nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);

        ensureNotificationChannel();
        startForeground(NOTIF_ID, buildNotification("K90U 功耗监测已启动", "正在后台持久采集前/后台功耗..."));

        try {
            if (pm != null) {
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "k90umonitor:bg_sample");
                wakeLock.setReferenceCounted(false);
                wakeLock.acquire();
            }
        } catch (Throwable ignored) {}

        long now = System.currentTimeMillis();
        lastEventQueryMs = now - 30000L;
        lastTickMs = now;

        scheduler = Executors.newSingleThreadScheduledExecutor();
        scheduler.scheduleAtFixedRate(new Runnable() {
            @Override
            public void run() {
                try {
                    sampleOnce();
                } catch (Throwable ignored) {}
            }
        }, 0, SAMPLE_INTERVAL_SEC, TimeUnit.SECONDS);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        running = true;
        return START_STICKY;
    }

    private void sampleOnce() {
        long now = System.currentTimeMillis();
        int dtSec = (int) Math.max(1L, Math.min(10L, Math.round((now - lastTickMs) / 1000.0)));
        if (tickCount == 0) dtSec = SAMPLE_INTERVAL_SEC;
        lastTickMs = now;
        tickCount++;

        boolean screenOn = pm == null || pm.isInteractive();
        latestScreenOn = screenOn;

        // 1. Update foreground app & background FGS from UsageEvents
        if (usm != null && hasUsagePermission(this)) {
            pollUsageEvents(now);
            if (tickCount % 5 == 1) {
                pollBackgroundFgsTotals(now);
            }
        }

        // 2. Read hardware metrics
        MetricsReader.Snapshot snap = MetricsReader.read(this);
        latestSnapshot = snap;
        latestFgPkg = screenOn ? currentFgPkg : PowerStatsStore.PKG_SCREEN_OFF;
        latestFgLabel = store.resolveLabel(latestFgPkg);

        // 3. Collect currently active background packages (excluding self & current fg)
        List<String> bgList = new ArrayList<String>();
        String selfPkg = getPackageName();
        for (String p : activeFgsPkgs) {
            if (!selfPkg.equals(p) && !p.equals(currentFgPkg)) {
                bgList.add(p);
            }
        }

        // 4. Record into persistent store
        store.recordSample(now, dtSec, screenOn, currentFgPkg, snap, bgList);

        // 5. Persist summary every 10s (5 ticks)
        if (tickCount % 5 == 0) {
            store.saveToDisk();
        }

        // 6. Update persistent foreground notification every 4s (2 ticks)
        if (tickCount % 2 == 1 && nm != null) {
            PowerStatsStore.Summary sum = store.getSummaryCopy();
            String title = MetricsReader.fmt1(snap.powerW) + "W | "
                    + Math.round(snap.currentMa) + "mA | "
                    + MetricsReader.fmt1(snap.tempC) + "°C | "
                    + snap.level + "%";
            String line2 = (screenOn ? ("前台:" + latestFgLabel) : "息屏待机")
                    + " · 息屏均:" + String.format(Locale.US, "%.2fW", sum.screenOffAvgW())
                    + " · 累计:" + PowerStatsStore.fmtDuration(sum.screenOnSec + sum.screenOffSec);
            nm.notify(NOTIF_ID, buildNotification(title, line2));
        }
    }

    private void pollUsageEvents(long now) {
        try {
            long begin = Math.max(now - 60000L, lastEventQueryMs - 500L);
            UsageEvents events = usm.queryEvents(begin, now);
            if (events == null) return;
            UsageEvents.Event ev = new UsageEvents.Event();
            String selfPkg = getPackageName();
            while (events.hasNextEvent()) {
                events.getNextEvent(ev);
                int type = ev.getEventType();
                String pkg = ev.getPackageName();
                if (pkg == null || pkg.length() == 0) continue;
                // 1 = ACTIVITY_RESUMED / MOVE_TO_FOREGROUND
                if (type == 1) {
                    currentFgPkg = pkg;
                } else if (type == 19) {
                    // 19 = FOREGROUND_SERVICE_START (API 29+)
                    if (!selfPkg.equals(pkg)) {
                        activeFgsPkgs.add(pkg);
                        store.recordBgWake(pkg, 0, ev.getTimeStamp());
                    }
                } else if (type == 20) {
                    // 20 = FOREGROUND_SERVICE_STOP (API 29+)
                    activeFgsPkgs.remove(pkg);
                }
            }
            lastEventQueryMs = now;
        } catch (Throwable ignored) {}
    }

    private void pollBackgroundFgsTotals(long now) {
        try {
            List<UsageStats> list = usm.queryUsageStats(
                    UsageStatsManager.INTERVAL_DAILY, now - 6L * 3600L * 1000L, now);
            if (list == null) return;
            Method getFgsMethod = null;
            try {
                getFgsMethod = UsageStats.class.getMethod("getTotalTimeForegroundServiceUsed");
            } catch (Throwable ignored) {}
            if (getFgsMethod == null) return;

            String selfPkg = getPackageName();
            for (UsageStats u : list) {
                String pkg = u.getPackageName();
                if (pkg == null || selfPkg.equals(pkg)) continue;
                Object val = getFgsMethod.invoke(u);
                if (!(val instanceof Long)) continue;
                long totalMs = ((Long) val).longValue();
                if (totalMs <= 0) continue;
                Long prev = lastFgsTimeMap.get(pkg);
                lastFgsTimeMap.put(pkg, totalMs);
                if (prev != null && totalMs > prev.longValue()) {
                    // This app's background foreground-service accumulated time in the last 10s!
                    activeFgsPkgs.add(pkg);
                    long deltaSec = Math.max(1L, (totalMs - prev.longValue()) / 1000L);
                    store.recordBgWake(pkg, deltaSec, now);
                } else if (prev != null && totalMs == prev.longValue()) {
                    activeFgsPkgs.remove(pkg);
                }
            }
        } catch (Throwable ignored) {}
    }

    private void ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < 26 || nm == null) return;
        try {
            Class<?> chCls = Class.forName("android.app.NotificationChannel");
            Constructor<?> ctor = chCls.getConstructor(String.class, CharSequence.class, int.class);
            // IMPORTANCE_LOW = 2 (no sound, persistent in shade)
            Object ch = ctor.newInstance(CHANNEL_ID, "K90U 功耗持久监测", 2);
            Method setSound = chCls.getMethod("setSound", android.net.Uri.class, android.media.AudioAttributes.class);
            setSound.invoke(ch, null, null);
            Method create = NotificationManager.class.getMethod("createNotificationChannel", chCls);
            create.invoke(nm, ch);
        } catch (Throwable ignored) {}
    }

    private Notification buildNotification(String title, String content) {
        Intent open = new Intent(this, MonitorActivity.class);
        open.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= 23) flags |= 67108864; // FLAG_IMMUTABLE
        PendingIntent pi = PendingIntent.getActivity(this, 0, open, flags);

        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            try {
                Constructor<Notification.Builder> c = Notification.Builder.class
                        .getConstructor(Context.class, String.class);
                b = c.newInstance(this, CHANNEL_ID);
            } catch (Throwable t) {
                b = new Notification.Builder(this);
            }
        } else {
            b = new Notification.Builder(this);
        }
        return b.setSmallIcon(R.drawable.ic_monitor)
                .setContentTitle(title)
                .setContentText(content)
                .setContentIntent(pi)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .build();
    }

    @Override
    public void onDestroy() {
        running = false;
        if (scheduler != null) scheduler.shutdownNow();
        if (store != null) store.saveToDisk();
        if (wakeLock != null) {
            try { if (wakeLock.isHeld()) wakeLock.release(); } catch (Throwable ignored) {}
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
