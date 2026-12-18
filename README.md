# ClashCtl (`clashctl-app`)

> 本项目仅作为个人学习研究。

一套围绕 **Mac Clash / mihomo + Tailscale** 打造的轻量级跨端代理控制工具：集中管理 Mac 上的规则与节点，让 Android 与 iPad 设备一键切换走 Mac 代理或直连，并提供端到端连通性验证。

---

## 整体架构

```text
┌─────────────────────────┐        ┌──────────────────────────────┐
│  Android 客户端          │        │  iPad (iOS / iPadOS) 客户端   │
│  android/               │        │  ios/                        │
│  · 写 Global.HTTP_PROXY │        │  · 远程控制 Mac 动态 PAC      │
│  · QS 磁贴 / 自动模式    │        │  · Wi-Fi 一次性填入 PAC URL   │
└───────────┬─────────────┘        └──────────────┬───────────────┘
            │              Tailscale               │
            │           (100.64.0.0/10)            │
            ▼                                      ▼
┌─────────────────────────────────────────────────────────────────┐
│  Mac (Tailscale IP)                                             │
│                                                                 │
│  ┌───────────────────────────┐    ┌──────────────────────────┐  │
│  │ mac/ (clashctl-pacd)      │    │ Clash Party / mihomo     │  │
│  │ · :7895 /proxy.pac (动态) │    │ · :7890 mixed-port       │  │
│  │ · /status /on /off /toggle│    │ · allow-lan: true        │  │
│  └───────────────────────────┘    └──────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
```

---

## ⚙️ 环境变量配置（首次使用必读）

仓库中 **没有任何写死的 IP / 端口 / 签名信息**，全部通过仓库根目录的 `.env` 文件注入。请务必先完成这一步，再构建任何一端。

### 第 1 步：创建你自己的 `.env`

```bash
cd clashctl-app
cp .env.example .env
```

> `.env` 已在 `.gitignore` 中，永远不会被提交到 git；`.env.example` 是入库的模板。

### 第 2 步：查询并填写你自己的值

用任意编辑器打开 `.env`（例如 `nano .env` 或 `open -e .env`），按下表逐项修改：

| 变量 | 必填 | 你的值怎么查 |
|---|---|---|
| `CLASHCTL_PROXY_HOST` | 移动端构建必填 | 在 **Mac** 终端运行 `tailscale ip -4`（或打开 Tailscale App 查看），输出形如 `100.x.y.z` |
| `CLASHCTL_PROXY_PORT` | 否 | Mac Clash Party / mihomo 的 mixed-port，默认 `7890`；不确定就看 Clash Party「设置 → 端口」 |
| `CLASHCTL_PAC_PORT` | 否 | Mac PAC 服务端口，保持默认 `7895` 即可（只要没被占用） |
| `CLASHCTL_BUNDLE_ID_PREFIX` | iOS 必填 | 自定义反向域名，如 `com.yourname` |
| `CLASHCTL_BUNDLE_ID` | iOS 必填 | 完整包名，如 `com.yourname.clashctl` |
| `CLASHCTL_APPLE_TEAM_ID` | iOS 必填 | 终端运行 `security find-identity -v -p codesigning`，输出 `"Apple Development: xxx (XXXXXXXXXX)"` 括号里的 **10 位大写字母数字** 就是 Team ID（免费个人账号也有） |
| `CLASHCTL_IOS_DEVICE_UDID` | 否 | 终端运行 `xcrun devicectl list devices`，`Identifier` 列的值；留空则自动检测 USB 设备 |
| `CLASHCTL_SDK` / `CLASHCTL_BT` / `CLASHCTL_ANDROID_JAR` / `CLASHCTL_JAVA_HOME` | 否 | Android 构建路径，留空自动探测 |

### 第 3 步：让改动生效

| 你改了什么 | 需要重跑什么 |
|---|---|
| 代理 IP / 端口 | Mac：`./mac/install-pacd.sh`；Android：`./android/build.sh`；iOS：`./ios/build-install.sh` |
| Team ID / Bundle ID | 仅 iOS：`./ios/build-install.sh` |
| PAC 端口 | Mac：`./mac/install-pacd.sh`，同时 iPad Wi-Fi 里的 PAC URL 端口也要同步改 |

> 规则：**在 Shell 中已 `export` 的同名变量优先级高于 `.env`**，方便临时覆盖，例如
> `CLASHCTL_PROXY_PORT=8080 ./ios/build-install.sh`。

---

## 组件目录与导航

| 目录 | 组件 | 技术栈 | 核心能力 | 文档 |
|---|---|---|---|---|
| [`android/`](android/) | Android 客户端 | Java 8 + Android Framework（无 Gradle） | 读写 `Settings.Global.HTTP_PROXY`、QS 磁贴、保存/还原旧代理、Tailscale 自动模式前台服务、开机自启 | [android/README.md](android/README.md) |
| [`ios/`](ios/) | iOS / iPadOS 客户端 | Swift 5 + SwiftUI + Network.framework + xcodegen | 远程一键切换 Mac 动态 PAC、Tailscale 检测、Wi-Fi 代理状态识别、裸 Socket 端到端 204 / 出口 IP 验证 | [ios/README.md](ios/README.md) |
| [`mac/`](mac/) | macOS PAC 控制服务 | Swift + Network.framework + launchd | 零依赖单二进制 `clashctl-pacd`，提供动态 `/proxy.pac`、JSON/HTML 控制面、来源网段校验、mihomo 健康探测与 PAC 拉取审计 | [mac/README.md](mac/README.md) |
| [`docs/`](docs/) | 架构与排查笔记 | Markdown | iOS 系统代理限制调研、ATS 冲突坑点、签名与实机验证经验沉淀 | [docs/README.md](docs/README.md) |

---

## 快速上手（完成 `.env` 后）

### 1. Mac 端前置条件

- 安装并登录 **Tailscale**（记录本机 Tailscale IP，填入 `CLASHCTL_PROXY_HOST`）
- 运行 **Clash Party / mihomo**，开启 `allow-lan: true` 并监听 `*:7890`

### 2. 启动 Mac 动态 PAC 服务（供 iOS 客户端使用）

```bash
./mac/install-pacd.sh
```

### 3. 构建移动端

- **Android**：`./android/build.sh`（产出 `android/build/clashctl.apk`）
- **iOS / iPadOS**：`./ios/build-install.sh`（自动检测已连接 USB iPad，签名编译并安装启动）
