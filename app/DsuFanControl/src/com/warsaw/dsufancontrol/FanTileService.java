package com.warsaw.dsufancontrol;

import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class FanTileService extends TileService {
    private static final String[] CYCLE = { "auto", "1", "2", "3", "4", "0" };
    private final ExecutorService exec = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private String currentMode = "auto";

    @Override
    public void onStartListening() {
        super.onStartListening();
        exec.execute(new Runnable() {
            @Override
            public void run() {
                final FanClient.Status st = FanClient.getStatus();
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() { applyTile(st); }
                });
            }
        });
    }

    @Override
    public void onClick() {
        super.onClick();
        final String next = nextMode(currentMode);
        exec.execute(new Runnable() {
            @Override
            public void run() {
                final FanClient.Status st = FanClient.setMode(next);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() { applyTile(st); }
                });
            }
        });
    }

    private String nextMode(String cur) {
        for (int i = 0; i < CYCLE.length; i++) {
            if (CYCLE[i].equals(cur)) return CYCLE[(i + 1) % CYCLE.length];
        }
        return "auto";
    }

    private void applyTile(FanClient.Status st) {
        Tile tile = getQsTile();
        if (tile == null) return;
        if (st.error != null) {
            tile.setState(Tile.STATE_UNAVAILABLE);
            tile.setLabel("散热风扇");
            tile.updateTile();
            return;
        }
        currentMode = st.mode;
        boolean on = !"0".equals(st.mode);
        tile.setState(on ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setLabel("风扇 " + st.modeLabel());
        try {
            tile.setSubtitle(st.rpm + " RPM · " + st.temp);
        } catch (Throwable ignored) {}
        tile.updateTile();
    }

    @Override
    public void onDestroy() {
        super.onDestroy();
        exec.shutdownNow();
    }
}
