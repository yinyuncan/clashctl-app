package com.yuncan.clashctl;

import android.app.Activity;
import android.content.Context;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;

public class MainActivity extends Activity {

    private TextView status;
    private TextView testResult;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        status = findViewById(R.id.status);
        testResult = findViewById(R.id.test_result);

        findViewById(R.id.btn_on).setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                ProxyStore.enable(MainActivity.this);
                refresh();
            }
        });

        findViewById(R.id.btn_off).setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                ProxyStore.disable(MainActivity.this);
                refresh();
            }
        });

        findViewById(R.id.btn_test).setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                testResult.setText("测试中...");
                final String host = ProxyStore.host(MainActivity.this);
                final int port = ProxyStore.port(MainActivity.this);
                final Context ctx = MainActivity.this;
                new Thread(new Runnable() {
                    @Override public void run() {
                        final String r = ConnectivityTest.run(ctx, host, port);
                        new android.os.Handler(android.os.Looper.getMainLooper()).post(
                                new Runnable() {
                                    @Override public void run() { testResult.setText(r); }
                                });
                    }
                }).start();
            }
        });

        refresh();
    }

    private void refresh() {
        String cur = ProxyStore.current(this);
        boolean on = ProxyStore.isOn(this);
        status.setText("当前系统代理: " + (cur == null ? "未设置" : cur)
                + "\n目标代理:     " + ProxyStore.addr(this)
                + "\n状态: " + (on ? "● 已开启（走 Mac Clash）" : "○ 已关闭（手机直连）")
                + "\nTailscale:  " + (Tailscale.isUp(this) ? "● 已连接" : "○ 未检测到"));
    }
}
