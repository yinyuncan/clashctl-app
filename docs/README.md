# ClashCtl 架构调研与技术笔记

本目录沉淀项目在跨端（Android / iOS / macOS）实现过程中的关键技术调研、实机验证结论与踩坑记录，供后续迭代参考。

> 历史规划与设计草稿位于 `docs/superpowers/`（已在 `.gitignore` 中排除入库）。

---

## 1. 为什么 iOS 客户端不能像 Android / macOS 一样直接写系统代理

在真实 iPad Air (5th gen, iPadOS 27.2) 与 Xcode 27 环境下已逐一实证：

| 尝试路径 | 实机结果 | 根本原因 |
|---|---|---|
| **W1: `SCPreferences` + `SCNetworkProtocolSetConfiguration`** | `dlsym` 21/21 符号存在，但 `SCPreferencesCreate` 返回 `nil` | `SCPreferences` 是 macOS 专属 API（`API_UNAVAILABLE(ios)`），读写 `/Library/Preferences/SystemConfiguration/preferences.plist`，iOS 沙箱内不存在该路径且禁止访问。 |
| **W2: `SCDynamicStoreSetValue` (`State:/Network/Global/Proxies`)** | `configd` 拒绝写入 | 需要 Apple 私有 entitlement `com.apple.SystemConfiguration.SCDynamicStore-write-access`，非越狱第三方 App 无法获取。 |
| **`.mobileconfig` 描述文件**（`com.apple.wifi.managed` / `com.apple.SystemConfiguration`） | 无法安装 | `com.apple.wifi.managed` 与 `com.apple.proxy.http.global` 在 iOS 上强制要求**监管设备（Supervised / MDM）**，`com.apple.SystemConfiguration` 为 macOS MCX 专属。 |
| **`NEHotspotConfigurationManager`** | 无代理字段 | iOS 27 SDK 头文件仅提供 SSID/认证/生命周期配置，不暴露 HTTP 代理配置接口。 |
| **`NEPacketTunnelProvider`（NetworkExtension）** | 免费账号无法签发，且与 Tailscale 冲突 | Xcode 能力表明确 `NETWORK_EXTENSIONS` 仅对付费团队开放（不支持 `XCODE_FREE_PROGRAM`）；且非监管 iOS 同一时间仅允许运行 **一个** Personal VPN，启动自定义 Tunnel 会踢断 Tailscale，导致无法访问 Mac 的 `100.64.0.0/10` 地址。 |

**结论**：在免费开发者账号 + 非越狱 + 非监管 + 保留官方 Tailscale App 的约束下，**Mac 动态 PAC 服务 + iPad Wi-Fi 一次性填入自动代理 URL + 原生 `ClashCtl` 远程一键控制** 是综合体验最好的落地方案。

---

## 2. iOS 实机排障踩坑记录

### 2.1 `NSAppTransportSecurity` 中 `NSAllowsLocalNetworking` 会使 `NSAllowsArbitraryLoads` 失效

- **现象**：`Info.plist` 同时配置了 `NSAllowsArbitraryLoads = true` 和 `NSAllowsLocalNetworking = true` 时，iPadOS 27 仍对 Tailscale 网段（`100.99.182.3:7895`）及明文 HTTP 探针抛出：
  `The resource could not be loaded because the App Transport Security policy requires the use of a secure connection.`
- **原因**：Apple ATS 规则规定，一旦同时出现 `NSAllowsLocalNetworking` 等细化例外键，系统会忽略全局 `NSAllowsArbitraryLoads`（且 `NSAllowsLocalNetworking` 不包含 `100.64.0.0/10` CGNAT 网段）。
- **修复**：在 [`ios/project.yml`](../ios/project.yml) 中移除 `NSAllowsLocalNetworking`，仅保留 `NSAllowsArbitraryLoads: true`，实机立即恢复正常。

### 2.2 出口 IP 探测端点超时与代理生效判定

- **现象**：经代理明文请求 `http://api.ipify.org` 在部分节点下容易超过 6 秒超时；同时仅凭 `generate_204` 无法区分国内宽带直连与代理出网。
- **修复**：改用实测响应更稳定的 `http://checkip.amazonaws.com` 与 `https://checkip.amazonaws.com`，并以「**iPad 系统出口 IP == 经代理出口 IP**」作为 Wi-Fi 代理真正生效的精确判定条件。

### 2.3 避免控制面请求回环

- **实现**：[`ios/ClashCtl/Core/PacClient.swift`](../ios/ClashCtl/Core/PacClient.swift) 使用独立的 `URLSessionConfiguration.ephemeral` 并显式设置 `connectionProxyDictionary = [:]`，确保控制请求始终直连 Mac 的 `100.99.182.3:7895` 而不被系统代理拦截或形成回环。

### 2.4 PAC 脚本避免本地 DNS 泄漏

- **实现**：[`mac/pacd.swift`](../mac/pacd.swift) 对私有 IPv4/IPv6、Tailscale `100.64.0.0/10`、`.local`、`.ts.net` 使用正则和域名后缀判断，不调用会触发本地 `dnsResolve()` 的 `isInNet()`，把公网域名原样交给 Mac 端 mihomo 做远端 DNS 解析与规则分流。
