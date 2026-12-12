package com.warsaw.k90umonitor;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null) return;
        if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            SharedPreferences sp = context.getSharedPreferences(
                    PowerMonitorService.PREF_NAME, Context.MODE_PRIVATE);
            if (sp.getBoolean(PowerMonitorService.KEY_BG_ENABLED, false)) {
                PowerMonitorService.startSelf(context);
            }
        }
    }
}
