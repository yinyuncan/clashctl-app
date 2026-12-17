package com.yuncan.clashctl;

import android.content.Context;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;

/** 非主线程调用。TCP 探端口 + 经代理 GET generate_204 验证端到端出网。 */
public final class ConnectivityTest {

    private static final String PROBE_URL = "http://connectivitycheck.gstatic.com/generate_204";
    private static final String PROBE_HOST = "connectivitycheck.gstatic.com";

    private ConnectivityTest() {}

    public static String run(Context c, String host, int port) {
        StringBuilder sb = new StringBuilder();
        sb.append(tcpCheck(host, port));
        sb.append("\n").append(httpCheck(host, port));
        sb.append("\nTailscale: ").append(Tailscale.isUp(c) ? "已连接" : "未检测到 100.64/10 地址");
        return sb.toString();
    }

    private static String tcpCheck(String host, int port) {
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress(host, port), 2500);
            return "[OK] TCP " + host + ":" + port + " 可达";
        } catch (Exception e) {
            return "[FAIL] TCP " + host + ":" + port + " 不可达: " + e.getMessage();
        } finally {
            close(s);
        }
    }

    /** 绝对形式 URI 走 HTTP 代理（无需 CONNECT）；204 = Clash 出网正常。 */
    private static String httpCheck(String host, int port) {
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress(host, port), 2500);
            s.setSoTimeout(5000);
            String req = "GET " + PROBE_URL + " HTTP/1.0\r\n"
                    + "Host: " + PROBE_HOST + "\r\n"
                    + "Proxy-Connection: close\r\n\r\n";
            OutputStream os = s.getOutputStream();
            os.write(req.getBytes("UTF-8"));
            os.flush();
            BufferedReader br = new BufferedReader(new InputStreamReader(s.getInputStream(), "UTF-8"));
            String status = br.readLine(); // 例如 "HTTP/1.1 204 No Content"
            if (status != null && status.contains(" 204")) {
                return "[OK] 代理端到端: generate_204 → " + status;
            }
            return "[FAIL] 代理返回: " + (status == null ? "(空响应)" : status);
        } catch (Exception e) {
            return "[FAIL] 代理请求失败: " + e.getMessage();
        } finally {
            close(s);
        }
    }

    private static void close(Socket s) {
        try { s.close(); } catch (Exception ignored) {}
    }
}
