package com.yuncan.clashctl;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.ContentObserver;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputType;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;

public class MainActivity extends Activity {

    private static final String GRANT_CMD =
            "adb shell pm grant com.yuncan.clashctl android.permission.WRITE_SECURE_SETTINGS";

    private TextView status;
    private TextView testResult;
    private View permBanner;
    private Switch proxySwitch;
    private Switch autoSwitch;
    private Button addrButton;
    private boolean syncing;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ContentObserver observer = new ContentObserver(main) {
        @Override public void onChange(boolean self) { refresh(); }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        status = findViewById(R.id.status);
        testResult = findViewById(R.id.test_result);
        permBanner = findViewById(R.id.perm_banner);
        proxySwitch = findViewById(R.id.proxy_switch);
        autoSwitch = findViewById(R.id.auto_switch);
        addrButton = findViewById(R.id.btn_addr);

        proxySwitch.setOnCheckedChangeListener((v, checked) -> {
            if (syncing) return;
            boolean ok = checked ? ProxyStore.enable(this) : ProxyStore.disable(this);
            if (!ok) {
                android.widget.Toast.makeText(this,
                        "写入系统代理失败：需要 WRITE_SECURE_SETTINGS 授权（见顶部命令）",
                        android.widget.Toast.LENGTH_LONG).show();
            }
            refresh();
        });

        autoSwitch.setOnCheckedChangeListener((v, checked) -> {
            if (syncing) return;
            ProxyStore.setAuto(this, checked);
            if (checked) {
                if (Build.VERSION.SDK_INT >= 33
                        && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)
                               != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(
                            new String[]{android.Manifest.permission.POST_NOTIFICATIONS}, 1);
                }
                AutoProxyService.start(this);
            } else {
                AutoProxyService.stop(this);
            }
            refresh();
        });

        addrButton.setOnClickListener(v -> editAddress());

        findViewById(R.id.btn_test).setOnClickListener(v -> {
            testResult.setText("测试中...");
            final String host = ProxyStore.host(this);
            final int port = ProxyStore.port(this);
            new Thread(() -> {
                final String r = ConnectivityTest.run(this, host, port);
                main.post(() -> testResult.setText(r));
            }).start();
        });

        findViewById(R.id.btn_copy_adb).setOnClickListener(v -> {
            ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            cm.setPrimaryClip(ClipData.newPlainText("adb", GRANT_CMD));
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(Settings.Global.HTTP_PROXY), false, observer);
        refresh();
    }

    @Override
    protected void onPause() {
        super.onPause();
        getContentResolver().unregisterContentObserver(observer);
    }

    private void refresh() {
        permBanner.setVisibility(ProxyStore.isGranted(this) ? View.GONE : View.VISIBLE);
        syncing = true;
        proxySwitch.setChecked(ProxyStore.isOn(this));
        autoSwitch.setChecked(ProxyStore.isAuto(this));
        syncing = false;
        addrButton.setText("编辑 " + ProxyStore.addr(this));
        String cur = ProxyStore.current(this);
        status.setText("系统代理:  " + (cur == null ? "未设置" : cur)
                + "\n目标代理:  " + ProxyStore.addr(this)
                + "\n开关:      " + (ProxyStore.isOn(this) ? "● 已开启（走 Mac Clash）" : "○ 已关闭（直连）")
                + "\nTailscale: " + (Tailscale.isUp(this) ? "● 已连接" : "○ 未检测到"));
    }

    private void editAddress() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (24 * getResources().getDisplayMetrics().density);
        box.setPadding(pad, pad, pad, 0);

        final EditText hostField = new EditText(this);
        hostField.setHint("主机名或 IP（可用 Tailscale MagicDNS 名）");
        hostField.setText(ProxyStore.host(this));
        final EditText portField = new EditText(this);
        portField.setHint("端口");
        portField.setInputType(InputType.TYPE_CLASS_NUMBER);
        portField.setText(String.valueOf(ProxyStore.port(this)));

        box.addView(hostField);
        box.addView(portField);

        new AlertDialog.Builder(this)
                .setTitle("代理地址")
                .setView(box)
                .setPositiveButton("保存", (d, w) -> {
                    String h = hostField.getText().toString().trim();
                    int p;
                    try {
                        p = Integer.parseInt(portField.getText().toString().trim());
                    } catch (NumberFormatException ex) {
                        p = ProxyStore.DEFAULT_PORT;
                    }
                    if (p < 1 || p > 65535) p = ProxyStore.DEFAULT_PORT;
                    if (!h.isEmpty()) {
                        ProxyStore.setAddr(this, h, p);
                        refresh();
                    }
                })
                .setNegativeButton("取消", null)
                .show();
    }
}
