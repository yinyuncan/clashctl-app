package com.yuncan.clashctl;

import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

public class ProxyTile extends TileService {

    @Override
    public void onStartListening() {
        updateTile();
    }

    @Override
    public void onClick() {
        String cur = Settings.Global.getString(getContentResolver(), Settings.Global.HTTP_PROXY);
        if (MainActivity.PROXY_ADDR.equals(cur)) {
            Settings.Global.putString(getContentResolver(), Settings.Global.HTTP_PROXY, null);
        } else {
            Settings.Global.putString(getContentResolver(), Settings.Global.HTTP_PROXY, MainActivity.PROXY_ADDR);
        }
        updateTile();
    }

    private void updateTile() {
        Tile tile = getQsTile();
        if (tile == null) return;
        String cur = Settings.Global.getString(getContentResolver(), Settings.Global.HTTP_PROXY);
        boolean on = MainActivity.PROXY_ADDR.equals(cur);
        tile.setState(on ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setSubtitle(on ? "已开启 → Mac" : "已关闭");
        tile.updateTile();
    }
}
