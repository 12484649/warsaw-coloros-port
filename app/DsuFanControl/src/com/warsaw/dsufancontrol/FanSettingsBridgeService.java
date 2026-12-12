package com.warsaw.dsufancontrol;

import android.app.Service;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.ContentObserver;
import android.net.Uri;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class FanSettingsBridgeService extends Service {
    private static final String[] KEYS = {
        "cooling_fan_main_switch",
        "cooling_fan_mode_v3",
        "cooling_fan_mode_v2",
        "cooling_fan_mode_auto_control_switch",
        "cooling_fan_stepless_shifting_progress",
        "cooling_fan_stepless_shifting_level",
        "cooling_fan_customize_level"
    };

    private final ExecutorService exec = Executors.newSingleThreadExecutor();
    private ContentObserver observer;

    @Override
    public void onCreate() {
        super.onCreate();
        observer = new ContentObserver(new Handler(Looper.getMainLooper())) {
            @Override
            public void onChange(boolean selfChange, Uri uri) {
                syncFromSettings();
            }
        };
        ContentResolver cr = getContentResolver();
        for (String k : KEYS) {
            cr.registerContentObserver(Settings.System.getUriFor(k), false, observer);
        }
        syncFromSettings();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        syncFromSettings();
        return START_STICKY;
    }

    private void syncFromSettings() {
        ContentResolver cr = getContentResolver();
        int mainSwitch = Settings.System.getInt(cr, "cooling_fan_main_switch", 0);
        int progress = Settings.System.getInt(cr, "cooling_fan_stepless_shifting_progress", 50);
        int modeV3 = Settings.System.getInt(cr, "cooling_fan_mode_v3", 0);
        int modeV2 = Settings.System.getInt(cr, "cooling_fan_mode_v2", 0);
        int autoCtrl = Settings.System.getInt(cr, "cooling_fan_mode_auto_control_switch", 0);

        final String target;
        if (mainSwitch == 0) {
            target = "0";
        } else if (modeV3 == 1 || modeV2 == 1) {
            target = "4";
        } else if (progress > 0) {
            int lvl = (progress <= 25) ? 1 : (progress <= 50) ? 2 : (progress <= 75) ? 3 : 4;
            target = String.valueOf(lvl);
        } else if (autoCtrl == 1) {
            target = "auto";
        } else {
            target = "2";
        }

        exec.execute(new Runnable() {
            @Override
            public void run() {
                FanClient.setMode(target);
            }
        });
    }

    @Override
    public void onDestroy() {
        super.onDestroy();
        if (observer != null) {
            getContentResolver().unregisterContentObserver(observer);
        }
        exec.shutdownNow();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
