package com.warsaw.k90umonitor;

import android.app.Service;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.TextView;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class FloatingMonitorService extends Service {
    public static volatile boolean running = false;

    private WindowManager wm;
    private TextView overlay;
    private WindowManager.LayoutParams lp;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ExecutorService exec = Executors.newSingleThreadExecutor();

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            exec.execute(new Runnable() {
                @Override
                public void run() {
                    final MetricsReader.Snapshot s = (PowerMonitorService.running && PowerMonitorService.latestSnapshot != null)
                            ? PowerMonitorService.latestSnapshot
                            : MetricsReader.read(FloatingMonitorService.this);
                    final String appLabel = PowerMonitorService.running ? PowerMonitorService.latestFgLabel : "--";
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            if (overlay != null && s != null) {
                                overlay.setText(
                                    MetricsReader.fmt1(s.powerW) + "W | "
                                    + Math.round(s.currentMa) + "mA | "
                                    + MetricsReader.fmt1(s.tempC) + "°C | "
                                    + s.level + "%\n"
                                    + appLabel + " · 风扇:" + s.fanShort
                                    + " · RAM:" + s.memUsedMb + "M"
                                );
                            }
                        }
                    });
                }
            });
            mainHandler.postDelayed(this, 1000);
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        running = true;
        wm = (WindowManager) getSystemService(WINDOW_SERVICE);

        overlay = new TextView(this);
        overlay.setTextColor(Color.parseColor("#4ADE80"));
        overlay.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        int p = Math.round(8 * getResources().getDisplayMetrics().density);
        overlay.setPadding(p, p / 2, p, p / 2);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.argb(200, 17, 19, 24));
        bg.setCornerRadius(p);
        overlay.setBackground(bg);
        overlay.setText("监测启动中...");

        // 2038 = TYPE_APPLICATION_OVERLAY (API 26+)
        int type = Build.VERSION.SDK_INT >= 26 ? 2038 : WindowManager.LayoutParams.TYPE_PHONE;
        lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.TOP | Gravity.START;
        lp.x = 24;
        lp.y = 140;

        overlay.setOnTouchListener(new View.OnTouchListener() {
            int initX, initY;
            float touchX, touchY;
            @Override
            public boolean onTouch(View v, MotionEvent e) {
                if (e.getAction() == MotionEvent.ACTION_DOWN) {
                    initX = lp.x;
                    initY = lp.y;
                    touchX = e.getRawX();
                    touchY = e.getRawY();
                    return true;
                } else if (e.getAction() == MotionEvent.ACTION_MOVE) {
                    lp.x = initX + Math.round(e.getRawX() - touchX);
                    lp.y = initY + Math.round(e.getRawY() - touchY);
                    wm.updateViewLayout(overlay, lp);
                    return true;
                }
                return false;
            }
        });

        try {
            wm.addView(overlay, lp);
            mainHandler.post(tick);
        } catch (Throwable t) {
            running = false;
            stopSelf();
        }
    }

    @Override
    public void onDestroy() {
        running = false;
        mainHandler.removeCallbacks(tick);
        exec.shutdownNow();
        if (wm != null && overlay != null) {
            try { wm.removeView(overlay); } catch (Throwable ignored) {}
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
