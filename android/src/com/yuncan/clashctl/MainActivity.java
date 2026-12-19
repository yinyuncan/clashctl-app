package com.yuncan.clashctl;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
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
import android.widget.Toast;

public class MainActivity extends Activity {

    static final String GRANT_CMD =
            "adb shell pm grant com.yuncan.clashctl android.permission.WRITE_SECURE_SETTINGS";

    private TextView stateTitle;
    private TextView stateDesc;
    private TextView status;
    private TextView testResult;
    private TextView tsState;
    private View tsDot;
    private View permBanner;
    private View toggleButton;
    private TextView addrView;
    private Switch autoSwitch;
    private boolean syncing;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ContentObserver observer = new ContentObserver(main) {
        @Override public void onChange(boolean self) { refresh(); }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        stateTitle = findViewById(R.id.state_title);
        stateDesc = findViewById(R.id.state_desc);
        status = findViewById(R.id.status);
        testResult = findViewById(R.id.test_result);
        tsState = findViewById(R.id.ts_state);
        tsDot = findViewById(R.id.ts_dot);
        permBanner = findViewById(R.id.perm_banner);
        toggleButton = findViewById(R.id.btn_toggle);
        addrView = findViewById(R.id.addr);
        autoSwitch = findViewById(R.id.auto_switch);

        ShizukuGrant.init(this);

        toggleButton.setOnClickListener(v -> {
            if (ProxyStore.isOn(this)) {
                ProxyStore.disable(this);
            } else if (ProxyStore.isGranted(this)) {
                ProxyStore.enable(this);
            } else {
                ShizukuGrant.start(this);
                return;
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

        findViewById(R.id.btn_addr).setOnClickListener(v -> editAddress());

        findViewById(R.id.btn_test).setOnClickListener(v -> {
            testResult.setVisibility(View.VISIBLE);
            testResult.setText("测试中...");
            final String host = ProxyStore.host(this);
            final int port = ProxyStore.port(this);
            new Thread(() -> {
                final String r = ConnectivityTest.run(this, host, port);
                main.post(() -> testResult.setText(r));
            }).start();
        });

        findViewById(R.id.btn_self_grant).setOnClickListener(v -> ShizukuGrant.start(this));
        findViewById(R.id.btn_copy_adb).setOnClickListener(v -> showAdbCommand());
    }

    @Override
    protected void onResume() {
        super.onResume();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(Settings.Global.HTTP_PROXY), false, observer);
        refresh();
    }

    @Override
    protected void onDestroy() {
        ShizukuGrant.release();
        super.onDestroy();
    }

    @Override
    protected void onPause() {
        super.onPause();
        getContentResolver().unregisterContentObserver(observer);
    }

    void refresh() {
        boolean on = ProxyStore.isOn(this);
        boolean granted = ProxyStore.isGranted(this);
        boolean ts = Tailscale.isUp(this);

        permBanner.setVisibility(granted ? View.GONE : View.VISIBLE);

        stateTitle.setText(on ? "● 已开启" : "○ 已关闭");
        stateTitle.setTextColor(getColor(on ? R.color.state_on : R.color.state_off));
        stateDesc.setText(on ? "流量经 Mac 上的 Clash" : "当前直连，未使用代理");

        toggleButton.setActivated(on);
        ((Button) toggleButton).setText(on ? "关闭代理" : "开启代理");
        ((Button) toggleButton).setTextColor(getColor(on ? R.color.state_on : android.R.color.white));

        tsDot.setBackgroundTintList(ColorStateList.valueOf(
                getColor(ts ? R.color.state_on : R.color.state_off)));
        tsState.setText(ts ? "已连接" : "未连接");

        String cur = ProxyStore.current(this);
        status.setText(cur == null ? "未设置" : cur);

        addrView.setText(ProxyStore.addr(this));

        syncing = true;
        autoSwitch.setChecked(ProxyStore.isAuto(this));
        syncing = false;
    }

    void showAdbCommand() {
        TextView cmd = new TextView(this);
        cmd.setText(GRANT_CMD);
        cmd.setTypeface(android.graphics.Typeface.MONOSPACE);
        cmd.setTextIsSelectable(true);
        cmd.setTextSize(14);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        cmd.setPadding(pad, pad / 2, pad, 0);
        new AlertDialog.Builder(this)
                .setTitle("在电脑上执行（需已安装 adb）")
                .setView(cmd)
                .setPositiveButton("复制命令", (d, w) -> copyGrantCmd())
                .setNegativeButton("关闭", null)
                .show();
    }

    private void copyGrantCmd() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        cm.setPrimaryClip(ClipData.newPlainText("adb", GRANT_CMD));
        Toast.makeText(this, "已复制 adb 命令", Toast.LENGTH_SHORT).show();
    }

    private int getThemeTextColor(int attr) {
        android.util.TypedValue tv = new android.util.TypedValue();
        getTheme().resolveAttribute(attr, tv, true);
        return getColor(tv.resourceId);
    }

    private void editAddress() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        box.setPadding(pad, pad / 2, pad, 0);

        box.addView(fieldLabel("主机（IP 或 Tailscale 设备名）"));
        final EditText hostField = new EditText(this);
        hostField.setSingleLine();
        hostField.setText(ProxyStore.host(this));
        box.addView(hostField);

        box.addView(fieldLabel("端口"));
        final EditText portField = new EditText(this);
        portField.setInputType(InputType.TYPE_CLASS_NUMBER);
        portField.setSingleLine();
        portField.setText(String.valueOf(ProxyStore.port(this)));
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

    private TextView fieldLabel(String text) {
        TextView label = new TextView(this);
        label.setText(text);
        label.setTextColor(getThemeTextColor(android.R.attr.textColorSecondary));
        label.setTextSize(13);
        return label;
    }
}
