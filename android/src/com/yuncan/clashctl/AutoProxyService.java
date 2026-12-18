package com.yuncan.clashctl;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

/** Tailscale 上线自动开代理、掉线自动还原。NetworkCallback 去抖 2s。 */
public class AutoProxyService extends Service {

    private static final String CHANNEL = "auto_proxy";
    private static final int NOTIF_ID = 1;
    private static final long DEBOUNCE_MS = 2000;

    private final Handler main = new Handler(Looper.getMainLooper());
    private ConnectivityManager.NetworkCallback callback;
    private Runnable pendingCheck;

    static void start(Context c) {
        Intent i = new Intent(c, AutoProxyService.class);
        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i);
        else c.startService(i);
    }

    static void stop(Context c) {
        c.stopService(new Intent(c, AutoProxyService.class));
    }

    @Override public IBinder onBind(Intent intent) { return null; }

    @SuppressWarnings("deprecation")
    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        final String contentText = Tailscale.isUp(this) ? "监控中：Tailscale 已连接" : "监控中：等待 Tailscale";
        final PendingIntent tap = PendingIntent.getActivity(this, 0,
                new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);

        Notification n;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            nm.createNotificationChannel(new NotificationChannel(
                    CHANNEL, "自动代理", NotificationManager.IMPORTANCE_LOW));
            n = new Notification.Builder(this, CHANNEL)
                    .setSmallIcon(android.R.drawable.ic_menu_manage)
                    .setContentTitle("Clash 自动代理")
                    .setContentText(contentText)
                    .setContentIntent(tap)
                    .setOngoing(true)
                    .build();
        } else {
            n = new Notification.Builder(this)
                    .setSmallIcon(android.R.drawable.ic_menu_manage)
                    .setContentTitle("Clash 自动代理")
                    .setContentText(contentText)
                    .setContentIntent(tap)
                    .setPriority(Notification.PRIORITY_LOW)
                    .setOngoing(true)
                    .build();
        }
        startForeground(NOTIF_ID, n);

        ConnectivityManager cm = (ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
        unregisterCallback();
        callback = new ConnectivityManager.NetworkCallback() {
            @Override public void onAvailable(Network network) { scheduleCheck(); }
            @Override public void onLost(Network network) { scheduleCheck(); }
            @Override public void onCapabilitiesChanged(Network network, NetworkCapabilities caps) { scheduleCheck(); }
            @Override public void onLinkPropertiesChanged(Network network, LinkProperties lp) { scheduleCheck(); }
        };
        cm.registerNetworkCallback(new NetworkRequest.Builder().build(), callback);
        scheduleCheck();
        return START_STICKY;
    }

    private void scheduleCheck() {
        if (pendingCheck != null) main.removeCallbacks(pendingCheck);
        pendingCheck = new Runnable() {
            @Override public void run() { check(); }
        };
        main.postDelayed(pendingCheck, DEBOUNCE_MS);
    }

    private void check() {
        pendingCheck = null;
        boolean up = Tailscale.isUp(this);
        boolean on = ProxyStore.isOn(this);
        if (up && !on) ProxyStore.enable(this);
        else if (!up && on) ProxyStore.disable(this);
    }

    private void unregisterCallback() {
        if (callback != null) {
            try {
                ((ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE))
                        .unregisterNetworkCallback(callback);
            } catch (Exception ignored) {}
            callback = null;
        }
    }

    @Override
    public void onDestroy() {
        super.onDestroy();
        main.removeCallbacksAndMessages(null);
        pendingCheck = null;
        unregisterCallback();
    }
}
