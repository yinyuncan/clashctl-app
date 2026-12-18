import SwiftUI
import UIKit

struct HomeView: View {
    @State private var pacHost = ProxyStore.pacHost
    @State private var pacPortText = String(ProxyStore.pacPort)
    @State private var proxyHost = ProxyStore.proxyHost
    @State private var proxyPortText = String(ProxyStore.proxyPort)

    @State private var tailscale = Tailscale.Status(connected: false, ip: nil, interfaces: [])
    @State private var sysProxy = ProxyStore.systemProxy()
    @State private var pacStatus: PacClient.PacStatus?
    @State private var pacError: String?
    @State private var report: ConnectivityTest.Report?
    @State private var logs: [String] = []
    @State private var busy = false
    @State private var toggling = false
    @State private var showSetupSheet = false
    @State private var copiedToast: String?

    private var pacPort: Int { Int(pacPortText) ?? ProxyStore.defaultPacPort }
    private var proxyPort: Int { Int(proxyPortText) ?? ProxyStore.defaultProxyPort }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCard
                    statusGrid
                    actionBar
                    if let report {
                        verifyCard(report)
                    }
                    logCard
                }
                .padding(18)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("ClashCtl")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let copiedToast {
                        Text(copiedToast)
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }
                    Button {
                        showSetupSheet = true
                    } label: {
                        Label("Wi-Fi 设置引导", systemImage: "wifi.router")
                    }
                    Button {
                        Task { await refreshAll() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(busy || toggling)
                }
            }
            .refreshable {
                await refreshAll()
            }
            .task {
                appendLog("启动 ClashCtl v2.0 (Dynamic PAC + Tailscale)")
                await refreshAll()
                await runVerify()
            }
            .sheet(isPresented: $showSetupSheet) {
                setupSheet
            }
        }
    }

    // MARK: - Hero Control Card

    private var heroCard: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(heroDotColor)
                        .frame(width: 11, height: 11)
                    Text(heroHeadline)
                        .font(.title3.bold())
                }
                Text(heroSubline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text("PAC: \(ProxyStore.pacURL)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if toggling {
                ProgressView()
                    .frame(width: 51, height: 31)
            } else {
                Toggle("", isOn: Binding(
                    get: { pacStatus?.enabled ?? false },
                    set: { target in
                        Task { await switchPac(enabled: target) }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(pacStatus == nil && !toggling)
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var heroDotColor: Color {
        guard let pacStatus else { return .orange }
        if pacStatus.enabled && report?.systemProxyActive == true { return .green }
        if pacStatus.enabled { return .blue }
        return .gray
    }

    private var heroHeadline: String {
        guard let pacStatus else { return "未连接到 Mac PAC 服务" }
        if pacStatus.enabled {
            return report?.systemProxyActive == true
                ? "全局代理已生效 → \(pacStatus.proxyHost):\(pacStatus.proxyPort)"
                : "Mac 代理已开启（等待 iPad Wi-Fi 填入 PAC）"
        }
        return "已切换为直连（DIRECT）"
    }

    private var heroSubline: String {
        if let pacStatus {
            if pacStatus.enabled {
                return report?.systemProxyActive == true
                    ? "iPad Wi-Fi 流量正通过 Tailscale → Mac Clash Party 分流"
                    : "Mac 端已就绪，请点右上角「Wi-Fi 设置引导」一次性填入自动代理 URL"
            }
            return "Mac PAC 返回 DIRECT；随时打开开关即可切回 Mac Clash"
        }
        return pacError ?? "请确认 iPad 已连接 Tailscale 且 Mac clashctl-pacd 运行在 \(ProxyStore.pacHost):\(ProxyStore.pacPort)"
    }

    // MARK: - Status Grid

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
            statusTile(
                icon: "network",
                title: "Tailscale",
                value: tailscale.connected ? "已连接" : "未检测到",
                sub: tailscale.ip ?? "无 100.64/10 地址",
                ok: tailscale.connected
            )
            statusTile(
                icon: "server.rack",
                title: "Mac Clash (mihomo)",
                value: pacStatus?.mihomoReachable == true ? "在线" : "未检测到",
                sub: "\(proxyHost):\(proxyPort)",
                ok: pacStatus?.mihomoReachable == true
            )
            statusTile(
                icon: "wifi",
                title: "iPad Wi-Fi 代理",
                value: sysProxy.isConfigured ? "已配置" : "未配置",
                sub: sysProxy.summary,
                ok: sysProxy.isConfigured
            )
            statusTile(
                icon: "arrow.triangle.2.circlepath",
                title: "iPad PAC 拉取",
                value: (pacStatus?.pacHits ?? 0) > 0 ? "\(pacStatus!.pacHits) 次" : "0 次",
                sub: pacHitSubline,
                ok: (pacStatus?.pacHits ?? 0) > 0
            )
        }
    }

    private var pacHitSubline: String {
        guard let status = pacStatus, status.pacHits > 0 else {
            return "在 Wi-Fi 填入 PAC 后会自动记录"
        }
        let ip = status.lastPacClientIP ?? "?"
        let t = shortTime(status.lastPacFetchAt)
        return "最近 \(t) · 来自 \(ip)"
    }

    private func statusTile(icon: String, title: String, value: String, sub: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(ok ? .blue : .secondary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Circle()
                    .fill(ok ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
            }
            Text(value)
                .font(.headline)
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await runVerify() }
            } label: {
                Label(busy ? "验证中…" : "一键验证", systemImage: "checkmark.shield")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || toggling)

            Button {
                UIPasteboard.general.string = ProxyStore.pacURL
                flashToast("已复制 PAC URL")
                appendLog("已复制 PAC URL: \(ProxyStore.pacURL)")
            } label: {
                Label("复制 PAC URL", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)

            Button {
                showSetupSheet = true
            } label: {
                Label("配置与引导", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)

            Button {
                UIPasteboard.general.string = logs.joined(separator: "\n")
                flashToast("已复制日志")
            } label: {
                Label("复制日志", systemImage: "list.clipboard")
            }
            .buttonStyle(.bordered)
            .disabled(logs.isEmpty)
        }
    }

    // MARK: - Verification Results Card

    private func verifyCard(_ report: ConnectivityTest.Report) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("端到端连通性验证", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Text(report.systemProxyActive ? "Wi-Fi 代理生效" : "待配置 Wi-Fi 代理")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background((report.systemProxyActive ? Color.green : Color.orange).opacity(0.15))
                    .foregroundStyle(report.systemProxyActive ? .green : .orange)
                    .clipShape(Capsule())
            }
            ForEach(report.items) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(item.ok ? .green : .red)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.medium))
                        Text(item.detail)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                }
                if item.id != report.items.last?.id {
                    Divider()
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Diagnostic Log

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("诊断日志", systemImage: "terminal")
                    .font(.headline)
                Spacer()
                Button("清空") { logs = [] }
                    .font(.caption)
                    .disabled(logs.isEmpty)
            }
            if logs.isEmpty {
                Text("暂无日志")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(logs.suffix(120).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Setup & Config Sheet

    private var setupSheet: some View {
        NavigationStack {
            Form {
                Section("iPad 一次性 Wi-Fi 自动代理设置") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. 打开 iPad「设置 → 无线局域网」")
                        Text("2. 点击当前已连接 Wi-Fi 右侧的 ⓘ 按钮")
                        Text("3. 拉到最底部 →「配置代理」→ 选择「自动」")
                        Text("4. 在「URL」栏粘贴下方地址并点「存储」：")
                    }
                    .font(.subheadline)

                    HStack {
                        Text(ProxyStore.pacURL)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("复制") {
                            UIPasteboard.general.string = ProxyStore.pacURL
                            flashToast("已复制 PAC URL")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Text("提示：设置完成后 iPad 会自动拉取一次 PAC，返回本页刷新即可在「iPad PAC 拉取」卡片看到来自 iPad 的拉取记录。离开 Tailscale 或 Mac 休眠时会自动直连不断网。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Mac 动态 PAC 服务（clashctl-pacd）") {
                    TextField("Mac Tailscale IP / 主机名", text: $pacHost)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("PAC 端口（默认 \(ProxyStore.defaultPacPort)）", text: $pacPortText)
                        .keyboardType(.numberPad)
                }

                Section("Mac Clash / mihomo 代理地址") {
                    TextField("代理 IP / 主机名", text: $proxyHost)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("代理端口（默认 \(ProxyStore.defaultProxyPort)）", text: $proxyPortText)
                        .keyboardType(.numberPad)
                }

                Section {
                    Button("保存并立即刷新") {
                        saveSettings()
                        showSetupSheet = false
                        Task {
                            await refreshAll()
                            await runVerify()
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Wi-Fi 设置与服务器配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showSetupSheet = false }
                }
            }
        }
    }

    // MARK: - Actions

    private func saveSettings() {
        let cleanPacHost = pacHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanProxyHost = proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        ProxyStore.pacHost = cleanPacHost.isEmpty ? ProxyStore.defaultProxyHost : cleanPacHost
        ProxyStore.pacPort = (1...65535).contains(pacPort) ? pacPort : ProxyStore.defaultPacPort
        ProxyStore.proxyHost = cleanProxyHost.isEmpty ? ProxyStore.defaultProxyHost : cleanProxyHost
        ProxyStore.proxyPort = (1...65535).contains(proxyPort) ? proxyPort : ProxyStore.defaultProxyPort
        pacHost = ProxyStore.pacHost
        pacPortText = String(ProxyStore.pacPort)
        proxyHost = ProxyStore.proxyHost
        proxyPortText = String(ProxyStore.proxyPort)
        appendLog("已保存配置: PAC=\(ProxyStore.pacURL), Clash=\(ProxyStore.proxyAddress)")
    }

    private func refreshLocalState() {
        tailscale = Tailscale.check()
        sysProxy = ProxyStore.systemProxy()
    }

    private func refreshAll() async {
        refreshLocalState()
        appendLog("本地检测: Tailscale=\(tailscale.connected ? tailscale.ip ?? "UP" : "DOWN") | Wi-Fi代理=\(sysProxy.summary)")
        let res = await PacClient.fetchStatus(pacHost: ProxyStore.pacHost, pacPort: ProxyStore.pacPort)
        switch res {
        case .success(let st):
            pacStatus = st
            pacError = nil
            appendLog("Mac PAC 在线: mode=\(st.mode), mihomo=\(st.mihomoReachable), pacHits=\(st.pacHits)")
        case .failure(let err):
            pacStatus = nil
            pacError = "连接 Mac PAC 失败: \(err.localizedDescription)"
            appendLog(pacError!)
        }
    }

    private func switchPac(enabled: Bool) async {
        guard !toggling else { return }
        toggling = true
        defer { toggling = false }
        appendLog("切换 Mac PAC 模式 → \(enabled ? "开启 (PROXY)" : "直连 (DIRECT)")…")
        let res = await PacClient.setEnabled(enabled, pacHost: ProxyStore.pacHost, pacPort: ProxyStore.pacPort)
        switch res {
        case .success(let st):
            pacStatus = st
            pacError = nil
            appendLog("切换成功: mode=\(st.mode)")
            // Fetch updated PAC script right away to refresh any CFNetwork PAC cache
            _ = await PacClient.fetchPacScript(pacHost: ProxyStore.pacHost, pacPort: ProxyStore.pacPort)
        case .failure(let err):
            pacError = "切换失败: \(err.localizedDescription)"
            appendLog(pacError!)
        }
        await runVerify()
    }

    private func runVerify() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        refreshLocalState()
        let rep = await ConnectivityTest.runAll(
            pacHost: ProxyStore.pacHost,
            pacPort: ProxyStore.pacPort,
            proxyHost: ProxyStore.proxyHost,
            proxyPort: ProxyStore.proxyPort
        )
        report = rep
        appendLog(contentsOf: rep.logLines)
        // Re-check Wi-Fi proxy and PAC hit count after verify (which fetched /proxy.pac)
        refreshLocalState()
        if case .success(let st) = await PacClient.fetchStatus(pacHost: ProxyStore.pacHost, pacPort: ProxyStore.pacPort) {
            pacStatus = st
        }
    }

    private func appendLog(_ line: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        logs.append("[\(df.string(from: Date()))] \(line)")
    }

    private func appendLog(contentsOf lines: [String]) {
        for l in lines { appendLog(l) }
    }

    private func flashToast(_ msg: String) {
        withAnimation { copiedToast = msg }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run {
                withAnimation {
                    if copiedToast == msg { copiedToast = nil }
                }
            }
        }
    }

    private func shortTime(_ iso: String?) -> String {
        guard let iso else { return "-" }
        let parser = ISO8601DateFormatter()
        guard let date = parser.date(from: iso) else { return iso }
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df.string(from: date)
    }
}
