# ClashCtl Mac 动态 PAC 服务 (`clashctl-pacd`)

零第三方依赖的单文件 Swift 轻量守护进程，为局域网 / Tailscale 内的 iPad 等 iOS 设备提供**可远程一键开关的动态 PAC 脚本**、HTTP 控制面、Web 控制台与 PAC 拉取审计。

---

## 目录结构

```text
mac/
├── pacd.swift                      # Network.framework 实现的 HTTP + 动态 PAC 服务与 CLI
├── build-pacd.sh                   # 仅编译为当前目录 ./pacd
└── install-pacd.sh                 # 读根目录 .env → 编译到 ~/.local/bin → 注册开机自启 LaunchAgent
```

---

## 环境变量配置（手把手）

### 第 1 步：确保根目录有 `.env`

在仓库根目录执行（已做过可跳过）：

```bash
cd clashctl-app
cp .env.example .env
```

### 第 2 步：填写 Mac 端相关变量

| 变量 | 必填 | 怎么查 |
|---|---|---|
| `CLASHCTL_PROXY_HOST` | 可留空 | ★ 留空 = pacd 启动时**自动探测本机 Tailscale IP**（推荐）；也可手动填 `tailscale ip -4` 的输出 |
| `CLASHCTL_PROXY_PORT` | 否 | Mac Clash Party / mihomo 的 mixed-port，默认 `7890` |
| `CLASHCTL_PAC_PORT` | 否 | PAC 服务监听端口，默认 `7895` |
| `CLASHCTL_PACD_LABEL` | 否 | LaunchAgent 服务标签，默认 `com.clashctl.pacd`（多实例部署时可区分） |

### 第 3 步：安装并验证

```bash
./mac/install-pacd.sh
```

成功时最后会打印运行中服务的 JSON 状态，核对 `proxyHost` / `listenPort` 是否为你的值：

```json
{
  "enabled" : true,
  "listenPort" : 7895,
  "mihomoReachable" : true,
  "mode" : "proxy",
  "pacUrl" : "http://100.x.y.z:7895/proxy.pac",
  ...
}
```

> 想临时换端口重启：`CLASHCTL_PAC_PORT=8080 ./mac/install-pacd.sh`
>（Shell 环境变量优先级高于 `.env`。）

---

## 核心特性

- **动态 PAC（零额外本地 DNS 延迟）**：
  - **代理开启（`mode: proxy`）**：使用正则与后缀匹配把本机名、私网 IPv4/IPv6、Tailscale `100.64.0.0/10`、`*.local`、`*.ts.net` 直接放行 `DIRECT`（不调用 `isInNet(dnsResolve(host))`，避免触发本地 DNS 污染或延迟）；其余公网域名返回 `PROXY <proxyHost>:<proxyPort>; SOCKS <proxyHost>:<proxyPort>; DIRECT`（Tailscale 断开或 Mac 休眠时自动回落直连）。
  - **代理关闭（`mode: direct`）**：统一返回 `DIRECT`。
  - 响应头强制携带 `Cache-Control: no-store, no-cache, must-revalidate, max-age=0`、`Pragma: no-cache`、`Expires: 0`。
- **来源网段白名单**：仅放行回环（`127.0.0.1` / `::1`）、Tailscale（`100.64.0.0/10` / `fd7a:115c:a1e0::/48` / `fdaa:`）、链路本地（`169.254/16` / `fe80:`）与 RFC1918 私网（`10/8`、`172.16/12`、`192.168/16`），其余来源一律返回 `403 Forbidden`。
- **mihomo 实时健康检查**：自动探测 Clash Party 的 `/tmp/mihomo-party-*.sock` 控制套接字（失败时回退 TCP 探测 `127.0.0.1:<proxyPort>`，缓存 3 秒）。
- **PAC 拉取审计**：记录累计拉取次数、最近拉取时间与来源客户端 IP，供 iOS 客户端实时核验 Wi-Fi 自动代理是否连通。
- **状态持久化**：开关状态写入 `~/.config/clashctl-pacd/state.json`，服务重启后保持上次状态。

---

## 安装与服务管理

### 一键编译安装并启动（开机自启）

```bash
./mac/install-pacd.sh
```

该脚本会自动完成：
1. 编译 `mac/pacd.swift` → `~/.local/bin/clashctl-pacd`
2. 按环境变量生成 `~/Library/LaunchAgents/<CLASHCTL_PACD_LABEL>.plist`（默认 `com.clashctl.pacd.plist`）
3. 停掉同名/旧版（`com.yuncan.clashctl.pacd`）实例后通过 `launchctl bootstrap` 加载启动（`KeepAlive: true`，日志输出至 `/tmp/clashctl-pacd.log`）

### 常用运维命令

```bash
# 查看 LaunchAgent 状态与日志（LABEL 换成你的 CLASHCTL_PACD_LABEL）
launchctl print "gui/$(id -u)/com.clashctl.pacd" | head -20
tail -f /tmp/clashctl-pacd.log

# 重启 / 停止 / 卸载服务
launchctl kickstart -k "gui/$(id -u)/com.clashctl.pacd"
launchctl bootout "gui/$(id -u)/com.clashctl.pacd"
rm -f ~/Library/LaunchAgents/com.clashctl.pacd.plist ~/.local/bin/clashctl-pacd
```

---

## HTTP API 与命令行用法

默认监听 `0.0.0.0:<CLASHCTL_PAC_PORT，默认 7895>`（优先级：CLI 参数 > 环境变量 > 默认值）。

| HTTP 端点 | 方法 | 说明 |
|---|---|---|
| `/proxy.pac` | `GET` | 返回当前模式对应的动态 PAC 脚本，并计入拉取审计 |
| `/status` | `GET` | 返回 JSON 状态（`enabled`、`mode`、`pacUrl`、`mihomoReachable`、`pacHits` 等） |
| `/on` | `POST` / `GET` | 切换为代理模式并持久化 |
| `/off` | `POST` / `GET` | 切换为直连模式并持久化 |
| `/toggle` | `POST` / `GET` | 反转当前模式并持久化 |
| `/` | `GET` | 轻量 HTML 控制台（浏览器访问 `http://<你的Mac Tailscale IP>:7895/`） |

本机命令行快捷操作（与 HTTP 端点等价）：

```bash
~/.local/bin/clashctl-pacd status   # 查看完整 JSON 状态
~/.local/bin/clashctl-pacd on       # 开启代理模式
~/.local/bin/clashctl-pacd off      # 切换为直连模式
~/.local/bin/clashctl-pacd toggle   # 反转模式
~/.local/bin/clashctl-pacd pac      # 查看当前下发的 /proxy.pac 内容
```
