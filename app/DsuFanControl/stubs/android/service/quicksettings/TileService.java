package android.service.quicksettings;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

public class TileService extends Service {
    public Tile getQsTile() { return null; }
    public void onStartListening() {}
    public void onStopListening() {}
    public void onClick() {}
    @Override
    public IBinder onBind(Intent intent) { return null; }
}
