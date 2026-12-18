package com.yuncan.clashctl;

import android.database.ContentObserver;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

public class ProxyTile extends TileService {

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ContentObserver observer = new ContentObserver(main) {
        @Override public void onChange(boolean self) { updateTile(); }
    };

    @Override
    public void onStartListening() {
        super.onStartListening();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(Settings.Global.HTTP_PROXY), false, observer);
        updateTile();
    }

    @Override
    public void onStopListening() {
        super.onStopListening();
        getContentResolver().unregisterContentObserver(observer);
    }

    @Override
    public void onClick() {
        ProxyStore.toggle(this);
        updateTile();
    }

    private void updateTile() {
        Tile tile = getQsTile();
        if (tile == null) return;
        boolean on = ProxyStore.isOn(this);
        tile.setState(on ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setSubtitle(on ? "已开启 → " + ProxyStore.host(this) : "已关闭");
        tile.updateTile();
    }
}
