# ClashCtl Android 客户端

无 Gradle、纯 Android Framework 实现的轻量系统代理切换小工具：一键把 `Settings.Global.HTTP_PROXY` 切到 Mac 上的 Clash / mihomo（经 Tailscale），关闭时自动还原原值。

---

## 目录结构

```text
android/
├── build.sh                        # 读根目录 .env，生成 BuildConfig.java，再 aapt2 → javac → d8 → apksigner
├── AndroidManifest.xml             # 权限、Activity、QS 磁贴、前台服务、开机广播声明
├── res/
│   ├── drawable/                   # 矢量图标（应用图标 ic_launcher、磁贴图标 ic_tile）
│   ├── layout/activity_main.xml    # 主界面布局
│   └── values{,-night}/themes.xml  # 浅色 / 深色主题
└── src/com/yuncan/clashctl/
    ├── BuildConfig.java            # ★ 构建时由 build.sh 依据 .env 生成（不在源码中，勿手改）
    ├── MainActivity.java           # 主界面、开关、地址编辑弹窗、权限引导横幅、实时状态同步
    ├── ProxyTile.java              # 下拉栏 Quick Settings 磁贴，ContentObserver 实时联动
    ├── ProxyStore.java             # SharedPreferences 持久化、读写 HTTP_PROXY、保存/还原旧值
    ├── Tailscale.java              # 枚举 TRANSPORT_VPN 网络检测 100.64.0.0/10（避开蜂窝 CGNAT）
    ├── ConnectivityTest.java       # 裸 Socket TCP 探测 + 经代理 HTTP generate_204 端到端测试
    ├── AutoProxyService.java       # specialUse 前台服务，NetworkCallback 去抖 2s 自动开关代理
    └── BootReceiver.java           # 开机自启恢复自动模式
```

---

## 环境变量配置（手把手）

### 第 1 步：确保根目录有 `.env`

在仓库根目录执行（已做过可跳过）：

```bash
cd clashctl-app
cp .env.example .env
```

### 第 2 步：填写 Android 相关变量

用编辑器打开 `.env`，Android 端只关心这几项，**全部可留空自动探测**，但写死更稳：

| 变量 | 说明 | 怎么查 |
|---|---|---|
| `CLASHCTL_PROXY_HOST` | ★ 默认代理主机（App 首次启动的默认值） | Mac 终端 `tailscale ip -4` |
| `CLASHCTL_PROXY_PORT` | ★ 默认代理端口 | Clash Party 设置页 mixed-port，一般 `7890` |
| `CLASHCTL_SDK` | Android SDK 根目录 | 一般 `$HOME/Library/Android/sdk`；Android Studio → Settings → SDK Location 可见 |
| `CLASHCTL_BT` | build-tools 路径 | `ls $HOME/Library/Android/sdk/build-tools/` 选一个版本目录；留空自动选最新 |
| `CLASHCTL_ANDROID_JAR` | `android.jar` 路径 | `ls $HOME/Library/Android/sdk/platforms/` 对应目录下的 `android.jar`；留空自动选最新 |
| `CLASHCTL_JAVA_HOME` | JDK 17 根目录 | `/usr/libexec/java_home -v 17` 输出；留空自动探测 |

★ 标记的两项会在构建时被写入自动生成的 `BuildConfig.java`，成为 App 内「默认代理地址」。

### 第 3 步：构建验证

```bash
./android/build.sh
```

成功时最后一行会打印注入的默认值，例如：

```text
== done (DEFAULT_HOST=100.x.y.z DEFAULT_PORT=7890) ==
-rw-r--r--  android/build/clashctl.apk
```

> 想临时换地址不想改 `.env`？直接：`CLASHCTL_PROXY_HOST=100.x.y.z CLASHCTL_PROXY_PORT=8080 ./android/build.sh`
> （Shell 环境变量优先级高于 `.env`。）

---

## 构建与安装

### 1. 构建 APK

```bash
./android/build.sh
```

产物输出到 `android/build/clashctl.apk`（自动在 `android/build/debug.keystore` 生成并复用调试签名）。

### 2. 安装并授予 `WRITE_SECURE_SETTINGS`

```bash
adb install -r build/clashctl.apk
adb shell pm grant <你的包名> android.permission.WRITE_SECURE_SETTINGS
```

> 包名即 `AndroidManifest.xml` 里的 `package` 属性（默认 `com.yuncan.clashctl`，可自行修改）。
> `WRITE_SECURE_SETTINGS` 不会出现在系统权限页，只能通过 `adb shell pm grant` 授予；未授权时应用顶部会展示带一键复制功能的授权命令横幅。

---

## 功能与实现要点

- **一键开关与旧值还原**：开启代理时保存原有 `Settings.Global.HTTP_PROXY`，关闭时完整恢复。
- **双入口实时同步**：主界面与下拉栏 QS 磁贴均通过 `ContentObserver` 监听 `Settings.Global.HTTP_PROXY`，任意一侧切换另一侧立即刷新。
- **精准 Tailscale 检测**：仅当网络同时满足 `TRANSPORT_VPN` 且持有 `100.64.0.0/10` 地址时判定 Tailscale 在线，避免把运营商蜂窝 CGNAT 误判为 Tailscale。
- **自动模式与开机自启**：`AutoProxyService` 使用 `FOREGROUND_SERVICE_SPECIAL_USE`（`network_monitor` 子类型）监听网络变化并做 2 秒去抖；`BootReceiver` 在设备重启后自动恢复。
- **端到端连通性测试**：子线程执行 TCP 端口连通性测试，并通过绝对 URI `GET http://connectivitycheck.gstatic.com/generate_204` 经代理验证出网。
- **兼容性处理**：API 24 启动前台服务自动回退 `startService`，对厂商受限环境下的 `SecurityException` 做好容错。

---

## 常见问题

- **构建报「找不到 Android build-tools / android.jar / JDK」**：`.env` 中的 `CLASHCTL_SDK` 等路径写错或不存在的版本目录；按上表「怎么查」核对后重跑。
- **点击开关提示写入失败**：执行上述 `adb shell pm grant` 命令；部分国产 ROM 需在开发者选项中开启「USB 调试（安全设置）」。
- **代理开启但无法出网**：确认手机已连接 Tailscale，且 Mac 端 Clash Party / mihomo 已开启 `allow-lan: true` 并放行对应端口。
- **换了 Mac / 换了 Tailscale IP**：改 `.env` 的 `CLASHCTL_PROXY_HOST` 重新构建；或在 App 内「编辑地址」临时修改（持久化在手机上，不依赖重装）。
