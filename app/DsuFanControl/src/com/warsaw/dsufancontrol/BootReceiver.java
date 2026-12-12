package com.warsaw.dsufancontrol;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        try {
            context.startService(new Intent(context, FanSettingsBridgeService.class));
        } catch (Throwable ignored) {}
    }
}
