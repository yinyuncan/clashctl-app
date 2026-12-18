# ClashCtl iOS / iPadOS 客户端

面向 iPad 的原生 SwiftUI 代理控制与验证客户端（v2.0）：配合 Mac 端 [`clashctl-pacd`](../mac/README.md) 动态 PAC 服务，在 **无需越狱、无需监管 MDM、无需付费开发者账号、不抢占 Tailscale VPN 槽位** 的前提下，实现一键切换代理与端到端连通性验证。

---

## 为什么采用「动态 PAC + 远程控制」方案

在非越狱、非监管的 iPadOS 上，传统桌面/Android 方案均受系统硬限制（详细调研见 [`docs/README.md`](../docs/README.md)）：

- `SCPreferences` / `SCNetworkProtocolSetConfiguration` 为 macOS 专属，iOS 上 `SCPreferencesCreate` 必然返回 `nil`。
- `SCDynamicStoreSetValue` 写入 `State:/Network/Global/Proxies` 需要 Apple 私有 entitlement。
- `com.apple.wifi.managed` / `com.apple.proxy.http.global` 描述文件强制要求监管设备（Supervised MDM）。
- `NEPacketTunnelProvider` 需要付费 Apple Developer 账号（$99/年），且 iOS 单 VPN 槽位限制会导致启动自定义 VPN 时踢断 Tailscale，使 Mac 的 `100.x` 地址失联。

因此 iOS 客户端采用 **iPad 一次性配置 Wi-Fi 自动代理 URL + `ClashCtl` App 远程控制 Mac PAC 开关** 的方案：
- Tailscale 保持常驻，零 VPN 槽位冲突；
- 离开 Tailscale 或 Mac 休眠时，PAC 拉取失败自动回落 `DIRECT`，不会导致断网；
- 免费个人团队（7 天开发证书）即可签名使用。

---

## 目录结构

```text
ios/
├── project.yml                     # xcodegen 工程定义（Bundle ID / Team ID 均读环境变量）
├── genicon.swift                   # AppIcon 图标生成脚本
├── build-install.sh                # 读根目录 .env → 生成 GeneratedConfig.plist → 签名编译 → 安装启动
├── ClashCtl.xcodeproj              # xcodegen 生成产物
└── ClashCtl/
    ├── ClashCtlApp.swift           # SwiftUI App 入口
    ├── Core/
    │   ├── ProxyStore.swift        # ★ 默认值读 GeneratedConfig.plist + UserDefaults + Wi-Fi 代理状态
    │   ├── PacClient.swift         # 直连（绕过代理防回环）调用 Mac clashctl-pacd HTTP API
    │   ├── Tailscale.swift         # getifaddrs 枚举 100.64.0.0/10 检测 Tailscale 本地 IP
    │   └── ConnectivityTest.swift  # 裸 NWConnection TCP/204/出口 IP + 系统 URLSession 对比验证
    ├── UI/
    │   └── HomeView.swift          # 自适应主界面、开关、状态卡、验证结果卡、日志、配置引导弹窗
    └── Resources/
        ├── Info.plist              # xcodegen 生成（含 NSAllowsArbitraryLoads = true）
        ├── GeneratedConfig.plist   # ★ 构建时由 build-install.sh 依据 .env 生成（不入库，勿手改）
        └── Assets.xcassets/        # AppIcon 图标资源
```

---

## 环境变量配置（手把手）

### 第 1 步：确保根目录有 `.env`

在仓库根目录执行（已做过可跳过）：

```bash
cd clashctl-app
cp .env.example .env
```

### 第 2 步：填写 iOS 必需变量

用编辑器打开 `.env`，iOS 端关心这几项：

| 变量 | 必填 | 怎么查 |
|---|---|---|
| `CLASHCTL_APPLE_TEAM_ID` | ★ 必填 | 终端运行 `security find-identity -v -p codesigning`，输出 `"Apple Development: 邮箱 (XXXXXXXXXX)"` 括号里的 **10 位大写字母数字**；免费个人账号也有 |
| `CLASHCTL_BUNDLE_ID_PREFIX` | ★ 必填 | 自定义反向域名，如 `com.yourname`（换成自己的，避免与他人冲突） |
| `CLASHCTL_BUNDLE_ID` | ★ 必填 | 完整包名，如 `com.yourname.clashctl` |
| `CLASHCTL_PROXY_HOST` | ★ 必填 | Mac 终端 `tailscale ip -4`，输出形如 `100.x.y.z`（同时决定 App 默认 PAC 地址） |
| `CLASHCTL_PROXY_PORT` | 否 | Mac Clash mixed-port，默认 `7890` |
| `CLASHCTL_PAC_PORT` | 否 | Mac PAC 服务端口，默认 `7895`，须与 Mac 端一致 |
| `CLASHCTL_IOS_DEVICE_UDID` | 否 | `xcrun devicectl list devices` 的 `Identifier` 列；留空自动检测 USB 设备 |

### 第 3 步：构建验证

```bash
./ios/build-install.sh
```

脚本开始处会打印注入的配置（核对 Team ID / Bundle / proxy 地址是否为你自己的）：

```text
==> Target device: <UDID>
==> Bundle: com.yourname.clashctl (team XXXXXXXXXX), proxy 100.x.y.z:7890, PAC :7895
```

成功结尾：`** BUILD SUCCEEDED **` → `App installed` → `Launched application`。

> 这些变量在构建时写入两处：`project.yml`（签名身份/包名，经 xcodegen 插值）与
> `ClashCtl/Resources/GeneratedConfig.plist`（App 运行时默认代理/PAC 地址）。
> 想临时换值：`CLASHCTL_PROXY_HOST=100.x.y.z ./ios/build-install.sh`。

---

## 构建与安装

### 前置依赖

- Xcode（含 iOS SDK）与有效 Apple ID 登录（支持免费 Personal Team）
- `xcodegen`（`brew install xcodegen`）
- 已开启 **开发者模式**（设置 → 隐私与安全性 → 开发者模式）的 iPad

### 方式一：命令行一键构建安装（推荐）

连接并信任 USB iPad 后，在 `ios/` 目录执行：

```bash
./build-install.sh                # 设备取 CLASHCTL_IOS_DEVICE_UDID 或自动检测
./build-install.sh <DEVICE_UDID>  # 显式指定设备 UDID
```

### 方式二：仅验证编译（无签名）

```bash
CLASHCTL_BUNDLE_ID_PREFIX=com.example CLASHCTL_BUNDLE_ID=com.example.clashctl \
CLASHCTL_APPLE_TEAM_ID=FAKETEAMID xcodegen generate
xcodebuild -project ClashCtl.xcodeproj -scheme ClashCtl \
  -destination 'generic/platform=iOS' -derivedDataPath build-ios \
  CODE_SIGNING_ALLOWED=NO build
```

### 方式三：Xcode GUI（首次登录或 7 天续签）

先跑一次 `./build-install.sh`（生成 `GeneratedConfig.plist` 和工程），之后即可随时用 Xcode 打开 `ios/ClashCtl.xcodeproj` → 选中真机 iPad → `⌘R`。

> 免费个人 Team 签名有效期 7 天，到期重跑 `./build-install.sh` 或 Xcode `⌘R` 覆盖安装即可续签。

---

## iPad 一次性配置步骤

1. 确保 Mac 端已运行 [`mac/install-pacd.sh`](../mac/install-pacd.sh)，且 iPad 已连接 Tailscale。
2. 在 iPad 打开 **设置 → 无线局域网 → 当前 Wi-Fi 右侧 ⓘ → 配置代理 → 自动**。
3. 在 **URL** 栏填入（也可在 App 内点击「复制 PAC URL」直接粘贴）：
   ```
   http://<CLASHCTL_PROXY_HOST 的值>:<CLASHCTL_PAC_PORT 的值>/proxy.pac
   ```
4. 点击右上角 **存储**，返回 `ClashCtl` 点「刷新」或「一键验证」：
   - **iPad PAC 拉取** 卡片会显示来自 iPad 的拉取次数与时间；
   - **iPad 系统出口 IP** 与 **经代理出口 IP** 变为同一个海外代理 IP，顶部状态点变绿即生效。

---

## 使用与排障说明

- **切换模式**：点击顶部主卡片右侧 Toggle 即可向 Mac 发送 `POST /on` 或 `/off`。
- **PAC 缓存刷新**：iOS `CFNetwork` 会短暂缓存 Wi-Fi 自动代理脚本，切换后若旧连接仍维持原路由，等待几秒新建连接或开关一次 Wi-Fi 即可立即刷新。
- **覆盖范围**：Wi-Fi 自动代理对 Safari、Chrome、WebKit 及遵循 iOS 系统代理设置的 App 生效；原生 UDP/QUIC 流量或忽略系统 Wi-Fi 代理的 App 不受其影响。
- **修改服务器地址**：点击右上角「Wi-Fi 设置引导」或「配置与引导」按钮，可在 App 内随时修改（持久化在本机 UserDefaults，不依赖重装）。
- **重新生成图标**：在 `ios/` 目录执行 `swift genicon.swift`。
- **构建报签名/Team 错误**：确认 `.env` 的 `CLASHCTL_APPLE_TEAM_ID` 与 Xcode 登录账号一致；换了 Apple ID 后重新查询 Team ID。
