package com.yuncan.clashctl;

import android.app.Activity;
import android.os.Bundle;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.InetSocketAddress;
import java.net.Socket;

public class MainActivity extends Activity {

    static final String PROXY_ADDR = "100.99.182.3:7890";
    static final String MAC_IP = "100.99.182.3";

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
                Settings.Global.putString(getContentResolver(), Settings.Global.HTTP_PROXY, PROXY_ADDR);
                refresh();
            }
        });

        findViewById(R.id.btn_off).setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                Settings.Global.putString(getContentResolver(), Settings.Global.HTTP_PROXY, null);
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
        String cur = Settings.Global.getString(getContentResolver(), Settings.Global.HTTP_PROXY);
        boolean on = PROXY_ADDR.equals(cur);
        status.setText("当前系统代理: " + (cur == null ? "未设置" : cur)
                + "\n目标代理:     " + PROXY_ADDR
                + "\n状态: " + (on ? "● 已开启（走 Mac Clash）" : "○ 已关闭（手机直连）"));
    }

    private String doTest() {
        StringBuilder sb = new StringBuilder();
        // 1. TCP connect to clash port
        try {
            Socket s = new Socket();
            s.connect(new InetSocketAddress(MAC_IP, 7890), 2500);
            s.close();
            sb.append("[OK] Mac Clash 端口 7890 可达\n");
        } catch (Exception e) {
            sb.append("[FAIL] Mac Clash 7890 不可达: ").append(e.getMessage()).append("\n");
        }
        // 2. ping Mac tailscale IP
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"ping", "-c", "2", "-W", "2", MAC_IP});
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
