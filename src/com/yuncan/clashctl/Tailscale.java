package com.yuncan.clashctl;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Collections;

/** Tailscale 节点地址落在 100.64.0.0/10（CGNAT）。按地址检测，不依赖接口名。 */
public final class Tailscale {

    private Tailscale() {}

    public static boolean isUp() {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                for (InetAddress addr : Collections.list(ni.getInetAddresses())) {
                    if (addr instanceof Inet4Address && inCgnat(addr)) return true;
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    private static boolean inCgnat(InetAddress addr) {
        byte[] b = addr.getAddress();
        return b.length == 4 && (b[0] & 0xFF) == 100 && (b[1] & 0xFF) >= 64 && (b[1] & 0xFF) <= 127;
    }
}
