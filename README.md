# Clash控制 (clashctl)

Android 小工具：一键把系统全局代理（`Settings.Global.HTTP_PROXY`）切到 Mac 上的 Clash
（经 Tailscale），并提供 QS 磁贴、连通性测试与 Tailscale 自动开关模式。

## 构建

    ./build.sh          # 产出 clashctl.apk（已签名）

依赖：Android SDK build-tools 36.0.0、platform android-37.0、JDK 17。
路径可用 `CLASHCTL_SDK` / `CLASHCTL_BT` / `CLASHCTL_ANDROID_JAR` / `CLASHCTL_JAVA_HOME` 覆盖。

## 安装与授权

    adb install -r clashctl.apk
    adb shell pm grant com.yuncan.clashctl android.permission.WRITE_SECURE_SETTINGS

`WRITE_SECURE_SETTINGS` 只能 adb 授予（应用内横幅会显示该命令）。

## 功能

- Activity / QS 磁贴一键开关系统代理，关闭时还原之前的代理值
- 代理地址可编辑（IP 或 Tailscale MagicDNS 主机名），持久化于 SharedPreferences
- 连通性测试：TCP 端口 + 经代理 HTTP 204 端到端
- Tailscale 连接检测；自动模式（前台服务）：连接时开代理、断开时还原
- 代理开启时编辑地址：状态会显示为「关闭」（地址不匹配），下次网络变化按新地址重开；之后关闭时还原改地址前保存的旧值
