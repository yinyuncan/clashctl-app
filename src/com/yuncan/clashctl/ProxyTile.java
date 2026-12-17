package com.yuncan.clashctl;

import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

public class ProxyTile extends TileService {

    @Override
    public void onStartListening() {
        super.onStartListening();
        updateTile();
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
