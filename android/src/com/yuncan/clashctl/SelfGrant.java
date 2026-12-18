package com.yuncan.clashctl;

import android.app.AlertDialog;
import android.app.ProgressDialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.provider.Settings;
import android.text.InputType;
import android.util.Base64;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import io.github.muntashirakon.adb.AdbConnection;
import io.github.muntashirakon.adb.AdbStream;
import io.github.muntashirakon.adb.PairingConnectionCtx;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.security.KeyFactory;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.cert.Certificate;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.concurrent.TimeUnit;

/**
 * 通过本机「无线调试」自行执行 pm grant，免去电脑 adb。
 * 流程：配对（SPAKE2 交换 RSA 公钥）→ 连接无线调试端口 → shell:pm grant。
 * RSA 密钥（adb 客户端身份）保存在私有 SharedPreferences。
 */
final class SelfGrant {

    private static final String KEY_ADB = "adb_rsa_key";
    private static final String DEVICE_NAME = "clashctl";

    private SelfGrant() {}

    static boolean supported() {
        return Build.VERSION.SDK_INT >= 30;
    }

    static void start(final MainActivity a) {
        if (!supported()) {
            a.showAdbCommand();
            return;
        }
        new AlertDialog.Builder(a)
                .setTitle("一键授权（无需电脑）")
                .setMessage("全程在手机上完成，大约 1 分钟：\n\n"
                        + "1. 打开「开发者选项 → 无线调试」并开启（需连接 Wi‑Fi）\n"
                        + "2. 点「使用配对码配对设备」\n"
                        + "3. 把弹窗里的 6 位配对码和「IP 地址和端口」填到下一步")
                .setPositiveButton("下一步", (d, w) -> askPairing(a, null))
                .setNeutralButton("打开开发者选项", (d, w) -> {
                    try {
                        a.startActivity(new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS));
                    } catch (Exception ignore) {
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }

    // ---------------------------------------------------------------- 步骤 1：配对

    private static void askPairing(final MainActivity a, String error) {
        LinearLayout box = new LinearLayout(a);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(a, 20), dp(a, 4), dp(a, 20), 0);

        final EditText code = input(a, "6 位配对码", InputType.TYPE_CLASS_NUMBER);
        final EditText addr = input(a, "IP 地址和端口，例如 192.168.1.5:37123", InputType.TYPE_CLASS_TEXT);
        box.addView(code);
        box.addView(addr);
        if (error != null) box.addView(note(a, error));

        final AlertDialog dialog = new AlertDialog.Builder(a)
                .setTitle("使用配对码配对")
                .setMessage("请保持「使用配对码配对设备」弹窗打开，填写其中显示的内容。")
                .setView(box)
                .setPositiveButton("配对", null)
                .setNegativeButton("取消", null)
                .create();
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        dialog.setOnShowListener(d -> {
            code.requestFocus();
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
                String c = code.getText().toString().trim();
                String ad = addr.getText().toString().trim();
                if (!c.matches("\\d{6}") || parseAddr(ad).port <= 0) {
                    Toast.makeText(a, "请输入 6 位配对码和「IP 地址和端口」", Toast.LENGTH_SHORT).show();
                    return;
                }
                dialog.dismiss();
                pair(a, c, ad);
            });
        });
        dialog.show();
    }

    private static void pair(final MainActivity a, final String code, final String addr) {
        final ProgressDialog pd = ProgressDialog.show(a, null, "配对中...", true, false);
        new Thread(() -> {
            Exception failure = null;
            try {
                Addr ad = parseAddr(addr);
                List<String> hosts = hosts(a, ad.host);
                for (int i = 0; i < hosts.size(); i++) {
                    try {
                        PrivateKey key = key(a);
                        PairingConnectionCtx ctx = new PairingConnectionCtx(
                                hosts.get(i), ad.port, code.getBytes("UTF-8"), key, cert(publicKey(a, key)),
                                DEVICE_NAME);
                        ctx.start();
                        ctx.close();
                        failure = null;
                        break;
                    } catch (Exception e) {
                        failure = e;
                    }
                }
            } catch (Exception e) {
                failure = e;
            }
            final Exception err = failure;
            a.runOnUiThread(() -> {
                pd.dismiss();
                if (err == null) {
                    askConnect(a, addr, null);
                } else {
                    askPairing(a, "配对失败：" + describe(err)
                            + "\n请确认无线调试已开启、配对弹窗仍处于打开状态，然后重试。");
                }
            });
        }, "clashctl-pair").start();
    }

    // ---------------------------------------------------------------- 步骤 2：连接并授权

    private static void askConnect(final MainActivity a, final String pairAddr, String error) {
        LinearLayout box = new LinearLayout(a);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(a, 20), dp(a, 4), dp(a, 20), 0);

        Addr pa = parseAddr(pairAddr);
        final EditText addr = input(a, "IP 地址和端口，例如 192.168.1.5:40125", InputType.TYPE_CLASS_TEXT);
        if (pa.host != null) addr.setText(pa.host + ":");
        box.addView(addr);
        if (error != null) box.addView(note(a, error));

        final AlertDialog dialog = new AlertDialog.Builder(a)
                .setTitle("配对成功")
                .setMessage("请关闭配对弹窗，回到「无线调试」主页面，把页面上方的「IP 地址和端口」填进来"
                        + "（注意：端口和配对时不同）。")
                .setView(box)
                .setPositiveButton("授权", null)
                .setNegativeButton("稍后", null)
                .create();
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        dialog.setOnShowListener(d -> {
            addr.requestFocus();
            addr.setSelection(addr.getText().length());
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
                String ad = addr.getText().toString().trim();
                if (parseAddr(ad).port <= 0) {
                    Toast.makeText(a, "格式应为 IP:端口", Toast.LENGTH_SHORT).show();
                    return;
                }
                dialog.dismiss();
                grant(a, ad);
            });
        });
        dialog.show();
    }

    private static void grant(final MainActivity a, final String addr) {
        final ProgressDialog pd = ProgressDialog.show(a, null, "正在授权...", true, false);
        new Thread(() -> {
            Exception failure = null;
            String output = "";
            AdbConnection conn = null;
            try {
                Addr hp = parseAddr(addr);
                PrivateKey key = key(a);
                conn = new AdbConnection.Builder(hosts(a, hp.host).get(0), hp.port)
                        .setPrivateKey(key)
                        .setCertificate(cert(publicKey(a, key)))
                        .setDeviceName(DEVICE_NAME)
                        .setApi(Build.VERSION.SDK_INT)
                        .connect(15, TimeUnit.SECONDS, true);
                AdbStream shell = conn.open("shell:" + MainActivity.GRANT_CMD.replaceFirst("^adb shell ", ""));
                InputStream in = shell.openInputStream();
                output = readAll(in);
                shell.close();
            } catch (Exception e) {
                failure = e;
            } finally {
                if (conn != null) {
                    try { conn.close(); } catch (Exception ignore) {}
                }
            }
            final Exception err = failure;
            final String out = output.trim();
            a.runOnUiThread(() -> {
                pd.dismiss();
                boolean granted = ProxyStore.isGranted(a);
                if (granted) {
                    a.refresh();
                    Toast.makeText(a, "授权成功，现在可以开启代理了", Toast.LENGTH_LONG).show();
                } else if (err != null) {
                    askConnect(a, addr, "连接失败：" + describe(err) + "\n请确认填的是无线调试主页面的「IP 地址和端口」。");
                } else {
                    askConnect(a, addr, "授权未生效。" + (out.isEmpty() ? "" : "\n" + out));
                }
            });
        }, "clashctl-grant").start();
    }

    // ---------------------------------------------------------------- 工具

    private static final class Addr {
        final String host;
        final int port;

        Addr(String host, int port) {
            this.host = host;
            this.port = port;
        }
    }

    /** "host:port" 或仅 "port"；主机为空时为 null，端口非法时为 0。 */
    private static Addr parseAddr(String s) {
        String text = s == null ? "" : s.trim();
        int colon = text.lastIndexOf(':');
        String host = colon < 0 ? "" : text.substring(0, colon).trim();
        String port = colon < 0 ? text : text.substring(colon + 1).trim();
        int p;
        try {
            p = Integer.parseInt(port);
        } catch (NumberFormatException e) {
            p = 0;
        }
        return new Addr(host.isEmpty() ? null : host, p);
    }

    /** 地址中的主机部分；为空时依次尝试本机回环和各网卡的 IPv4 地址。 */
    private static List<String> hosts(Context c, String host) {
        List<String> out = new ArrayList<>();
        if (host != null && !host.isEmpty()) {
            out.add(host);
            return out;
        }
        out.add("127.0.0.1");
        try {
            Enumeration<NetworkInterface> ifs = NetworkInterface.getNetworkInterfaces();
            while (ifs != null && ifs.hasMoreElements()) {
                NetworkInterface nif = ifs.nextElement();
                if (nif.isLoopback() || !nif.isUp()) continue;
                Enumeration<InetAddress> addrs = nif.getInetAddresses();
                while (addrs.hasMoreElements()) {
                    InetAddress ia = addrs.nextElement();
                    if (ia instanceof Inet4Address && !ia.isLoopbackAddress()) out.add(ia.getHostAddress());
                }
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    private static String describe(Exception e) {
        String m = e.getMessage();
        return m == null || m.isEmpty() ? e.getClass().getSimpleName() : m;
    }

    private static String readAll(InputStream in) throws Exception {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int n;
        while ((n = in.read(buf)) > 0) bos.write(buf, 0, n);
        return new String(bos.toByteArray(), "UTF-8");
    }

    private static PrivateKey key(Context c) throws Exception {
        SharedPreferences p = c.getSharedPreferences("clashctl", Context.MODE_PRIVATE);
        String saved = p.getString(KEY_ADB, null);
        if (saved != null) {
            try {
                return KeyFactory.getInstance("RSA").generatePrivate(new PKCS8EncodedKeySpec(Base64.decode(saved, Base64.NO_WRAP)));
            } catch (Exception ignore) {
            }
        }
        java.security.KeyPair kp = KeyPairGenerator.getInstance("RSA").genKeyPair();
        p.edit().putString(KEY_ADB, Base64.encodeToString(kp.getPrivate().getEncoded(), Base64.NO_WRAP)).apply();
        return kp.getPrivate();
    }

    private static PublicKey publicKey(Context c, PrivateKey key) throws Exception {
        return KeyFactory.getInstance("RSA").generatePublic(
                new java.security.spec.RSAPublicKeySpec(
                        java.security.interfaces.RSAPrivateCrtKey.class.cast(key).getModulus(),
                        java.security.interfaces.RSAPrivateCrtKey.class.cast(key).getPublicExponent()));
    }

    /** libadb 只用它取公钥；配对与连接过程不会要求客户端证书。 */
    private static Certificate cert(PublicKey pub) {
        return new PubCert(pub);
    }

    private static final class PubCert extends Certificate {
        private final PublicKey pub;

        PubCert(PublicKey pub) {
            super("clashctl");
            this.pub = pub;
        }

        @Override public byte[] getEncoded() { return null; }
        @Override public PublicKey getPublicKey() { return pub; }
        @Override public void verify(PublicKey key) {}
        @Override public void verify(PublicKey key, String sigProvider) {}
        @Override public String toString() { return "clashctl"; }
    }

    private static EditText input(Context c, String hint, int type) {
        EditText et = new EditText(c);
        et.setHint(hint);
        et.setInputType(type);
        et.setSingleLine();
        return et;
    }

    private static TextView note(Context c, String text) {
        TextView tv = new TextView(c);
        tv.setText(text);
        tv.setTextColor(c.getColor(R.color.warning_text));
        tv.setTextSize(13);
        tv.setPadding(0, dp(c, 8), 0, 0);
        return tv;
    }

    private static int dp(Context c, int d) {
        return (int) (d * c.getResources().getDisplayMetrics().density);
    }
}
