package com.yuncan.clashctl;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;

import java.net.Inet4Address;
import java.net.InetAddress;

/** Tailscale 走 VpnService：其网络带 TRANSPORT_VPN 且持有 100.64.0.0/10（CGNAT）地址。
 *  运营商蜂窝口也常分 100.64/10，但那是 TRANSPORT_CELLULAR —— 故必须同时要求 VPN 传输。 */
public final class Tailscale {

    private Tailscale() {}

    @SuppressWarnings("deprecation")
    public static boolean isUp(Context c) {
        ConnectivityManager cm = (ConnectivityManager) c.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return false;
        for (Network n : cm.getAllNetworks()) {
            NetworkCapabilities caps = cm.getNetworkCapabilities(n);
            if (caps == null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue;
            LinkProperties lp = cm.getLinkProperties(n);
            if (lp == null) continue;
            for (LinkAddress la : lp.getLinkAddresses()) {
                InetAddress addr = la.getAddress();
                if (addr instanceof Inet4Address && inCgnat(addr)) return true;
            }
        }
        return false;
    }

    private static boolean inCgnat(InetAddress addr) {
        byte[] b = addr.getAddress();
        return b.length == 4 && (b[0] & 0xFF) == 100 && (b[1] & 0xFF) >= 64 && (b[1] & 0xFF) <= 127;
    }
}
