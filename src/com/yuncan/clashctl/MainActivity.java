package com.yuncan.clashctl;

import android.app.Activity;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.InetSocketAddress;
import java.net.Socket;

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
                new Thread(new Runnable() {
                    @Override public void run() {
                        final String r = doTest();
                        runOnUiThread(new Runnable() {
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
                + "\n状态: " + (on ? "● 已开启（走 Mac Clash）" : "○ 已关闭（手机直连）"));
    }

    private String doTest() {
        String host = ProxyStore.host(this);
        int port = ProxyStore.port(this);
        StringBuilder sb = new StringBuilder();
        // 1. TCP connect to clash port
        try {
            Socket s = new Socket();
            s.connect(new InetSocketAddress(host, port), 2500);
            s.close();
            sb.append("[OK] Mac Clash 端口 ").append(port).append(" 可达\n");
        } catch (Exception e) {
            sb.append("[FAIL] Mac Clash ").append(port).append(" 不可达: ").append(e.getMessage()).append("\n");
        }
        // 2. ping Mac tailscale IP
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"ping", "-c", "2", "-W", "2", host});
            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
            String line;
            while ((line = br.readLine()) != null) {
                if (line.contains("avg") || line.contains("time=")) sb.append(line.trim()).append("\n");
            }
            br.close();
            int code = p.waitFor();
            if (code != 0) sb.append("[WARN] ping 退出码 ").append(code).append("（部分 ROM 限制 ping，忽略亦可）\n");
        } catch (Exception e) {
            sb.append("[WARN] ping 失败: ").append(e.getMessage()).append("\n");
        }
        return sb.toString();
    }
}
