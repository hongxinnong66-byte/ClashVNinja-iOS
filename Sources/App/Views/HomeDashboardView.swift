import SwiftUI
import UIKit

struct HomeDashboardView: View {
    @EnvironmentObject private var vm: RelayViewModel
    @State private var showQuickPasteSheet = false
    @State private var quickPasteInput = ""

    private var currentStaticIndex: Int {
        vm.staticEndpoints.firstIndex(where: { $0.name == vm.activeStaticName }) ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                topBrandBanner
                NavigationLink { RulesView() } label: {
                    HStack {
                        Label(vm.currentName, systemImage: "doc.text")
                        Spacer()
                        Text("\(vm.ruleLines.count) 条规则").font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(14).background(cardBackground)
                }
                networkSwitchCard
                routingModeCard
                if vm.activeProfile != .full {
                    currentChainNodeCard
                    staticResidentialCard
                } else {
                    NavigationLink { ProxyGroupsView() } label: {
                        HStack {
                            Label("当前策略组", systemImage: "wifi")
                            Spacer()
                            Text("\(vm.groupNames.count) 组").font(.caption)
                            Image(systemName: "chevron.right")
                        }.padding(14).background(cardBackground)
                    }
                }
                trafficWaveformCard
                VStack(spacing: 12) {
                    NavigationLink { SiteTestsView() } label: {
                        Label("网站测试与 IP 信息", systemImage: "safari")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    if let info = vm.exitIPInfo {
                        LabeledContent(info.country ?? "出口 IP", value: info.ip).font(.footnote)
                    }
                    Divider()
                    NavigationLink { ProxiesAndSubsView() } label: {
                        Label("订阅", systemImage: "tray.full")
                        Spacer()
                        Text(vm.subscriptionLastUpdated).font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                    }
                }.padding(14).background(cardBackground)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .navigationTitle("Clash V-Ninja")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await vm.verifyExitResidentialIP() }
                } label: {
                    HStack(spacing: 4) {
                        if vm.isCheckingExitIP {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "checkmark.shield")
                        }
                        Text("验出口IP")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .sheet(isPresented: $showQuickPasteSheet) {
            quickPasteSocksSheet
        }
    }

    // MARK: - 1. Brand Status Header
    private var topBrandBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(vm.isConnected
                          ? LinearGradient(colors: [Color.blue, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [Color.gray.opacity(0.35), Color.gray.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Clash V-Ninja iOS")
                        .font(.headline)
                    Circle()
                        .fill(vm.isConnected ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 8, height: 8)
                }
                Text(vm.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if vm.isConnected && vm.memoryAllocMB > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.1f MB", vm.memoryAllocMB))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(vm.memoryAllocMB < 38 ? .green : .orange)
                    Text("内核内存")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 2. Network Settings & Master TUN Toggle (Matches Screenshot "网络设置")
    private var networkSwitchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("网络设置", systemImage: "network")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if vm.isTransitioning {
                    ProgressView().scaleEffect(0.8)
                }
            }

            HStack(spacing: 8) {
                ForEach(EngineTunnelMode.allCases) { mode in
                    Button {
                    guard !vm.isConnected else {
                        vm.alertMessage = "请先关闭当前代理开关，再切换工作模式。"
                        return
                    }
                    if mode == .packetTunnel && !vm.hasBundledPacketTunnel {
                        vm.alertMessage = "当前已内置 Mihomo，但此安装包不含 VPN 扩展。LiveContainer 无法注册扩展。请使用独立安装且主应用与扩展均已获 Packet Tunnel 授权的 FullVPN 版。"
                        return
                    }
                    vm.tunnelMode = mode
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode == .packetTunnel ? "bolt.horizontal.circle.fill" : "laptopcomputer.and.iphone")
                                .font(.caption)
                            Text(mode.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(vm.tunnelMode == mode ? Color.blue : Color(UIColor.tertiarySystemFill))
                        )
                        .foregroundStyle(vm.tunnelMode == mode ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(vm.hasBundledPacketTunnel ? vm.tunnelMode.hint : "Mihomo 已内置 · 本地代理版不含 VPN 扩展。LiveContainer 无法注册 TUN，需独立签名安装 FullVPN。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.blue.opacity(0.28), lineWidth: 1)
                )

            HStack {
                Image(systemName: vm.isConnected ? "play.circle.fill" : "power.circle.fill")
                    .font(.title3)
                    .foregroundStyle(vm.isConnected ? .green : .secondary)
                Text(vm.tunnelMode == .packetTunnel ? "虚拟网卡全局接管" : "本地 SOCKS5 / HTTP 引擎")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { vm.isConnected },
                    set: { _ in vm.toggleConnection() }
                ))
                .labelsHidden()
                .tint(.blue)
                .disabled(vm.isTransitioning)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(vm.isConnected ? Color.green.opacity(0.11) : Color(UIColor.tertiarySystemFill))
            )

            if vm.tunnelMode == .localProxy {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $vm.enableBackgroundKeepAlive) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("后台静音播放")
                                .font(.caption.weight(.semibold))
                            Text("下次启动代理时生效。iOS 仍可能暂停后台应用。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.blue)

                    HStack(spacing: 8) {
                        Button {
                            UIPasteboard.general.string = "http://127.0.0.1:7899/pac.js"
                            vm.alertMessage = "已复制 Wi-Fi 自动代理地址！\n\n去 iPhone「设置 → Wi-Fi → 点当前Wi-Fi右边ⓘ → 配置代理 → 自动」粘贴保存即可（关闭本软件时会自动直连不断网）。"
                        } label: {
                            Label("复制 Wi-Fi PAC 地址", systemImage: "wifi.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.13)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIPasteboard.general.string = "socks5://127.0.0.1:1080#ClashVNinja本机引擎"
                            vm.alertMessage = "已复制本机 SOCKS5 管道节点！\n\n若需在 4G/5G 蜂窝流量下全局使用：打开手机上的 Shadowrocket 自动识别粘贴该节点，小火箭选「全局代理 → ClashVNinja本机引擎」，全手机流量即刻走本软件极速住宅 SOCKS5！"
                        } label: {
                            Label("复制 4G/5G 小火箭管道", systemImage: "antenna.radiowaves.left.and.right.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(UIColor.tertiarySystemFill).opacity(0.55)))
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 3. Current Node & Chained Front-Hop Card (Matches Screenshot "当前节点")
    private var currentChainNodeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("当前链式节点", systemImage: "wifi")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("前置专线 → 住宅 SOCKS5")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                    .foregroundStyle(.blue)
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.activeStaticName)
                        .font(.subheadline.weight(.bold))
                    Text("SOCKS5 静态住宅出口")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let delay = vm.nodeLatencies[vm.activeStaticName] {
                    Text("\(delay) ms")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.green.opacity(0.15)))
                        .foregroundStyle(.green)
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.blue.opacity(0.08))
            )

            // Front-Hop Picker ("⚡ 前置中转专线")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("前置机场跳板 (dialer-proxy)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("订阅更新: \(vm.subscriptionLastUpdated)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Menu {
                    ForEach(vm.frontHopNodes, id: \.self) { node in
                        Button {
                            vm.selectFrontHopNode(node)
                        } label: {
                            HStack {
                                Text(node)
                                if node == vm.selectedFrontHop {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text(vm.selectedFrontHop)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(UIColor.tertiarySystemFill))
                    )
                }
            }

            if let exit = vm.exitIPInfo {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前真实出口 IP: \(exit.ip)")
                            .font(.caption.weight(.bold))
                        Text("\([exit.country, exit.city, exit.org].compactMap { $0 }.joined(separator: " · "))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.green.opacity(0.1)))
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 4. Static Residential SOCKS5 Quick Card (Matches Screenshot "静态IP")
    private var staticResidentialCard: some View {
        let idx = currentStaticIndex
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("静态住宅 SOCKS5 配置", systemImage: "house.and.flag.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    quickPasteInput = ""
                    showQuickPasteSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.clipboard")
                        Text("一键粘贴账密")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.blue.opacity(0.5), lineWidth: 1))
                }
            }

            if vm.staticEndpoints.indices.contains(idx) {
                HStack(spacing: 8) {
                    TextField("服务器 IP / 域名", text: Binding(
                        get: { vm.staticEndpoints[idx].server },
                        set: {
                            vm.staticEndpoints[idx].server = $0
                            vm.recompileConfiguration()
                        }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(UIColor.tertiarySystemFill)))

                    TextField("端口", text: Binding(
                        get: { String(vm.staticEndpoints[idx].port) },
                        set: {
                            if let p = Int($0) {
                                vm.staticEndpoints[idx].port = p
                                vm.recompileConfiguration()
                            }
                        }
                    ))
                    .keyboardType(.numberPad)
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 74)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(UIColor.tertiarySystemFill)))
                }

                HStack(spacing: 8) {
                    TextField("SOCKS5 账号 (可选)", text: Binding(
                        get: { vm.staticEndpoints[idx].username },
                        set: {
                            vm.staticEndpoints[idx].username = $0
                            vm.recompileConfiguration()
                        }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(UIColor.tertiarySystemFill)))

                    SecureField("SOCKS5 密码", text: Binding(
                        get: { vm.staticEndpoints[idx].password },
                        set: {
                            vm.staticEndpoints[idx].password = $0
                            vm.recompileConfiguration()
                        }
                    ))
                    .textInputAutocapitalization(.never)
                    .font(.subheadline)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(UIColor.tertiarySystemFill)))
                }

                if vm.isConnected {
                    Button {
                        Task { await vm.hotReloadRunningEngine() }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("保存并热更新至运行隧道")
                        }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.14)))
                    }
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 5. Routing Mode Card (Matches Screenshot "代理模式": 规则 / 全局 / 直连)
    private var routingModeCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("代理模式", systemImage: "arrow.triangle.branch")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                ForEach(ProxyRoutingMode.allCases) { mode in
                    Button {
                        vm.routingMode = mode
                    } label: {
                        Text(mode.title)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(vm.routingMode == mode ? Color.blue : Color(UIColor.tertiarySystemFill))
                            )
                            .foregroundStyle(vm.routingMode == mode ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(vm.routingMode == .rule ? "按「\(vm.currentName)」从上到下匹配" : vm.routingMode.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                )
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 6. Real-Time Traffic Waveform Card (Matches Screenshot "流量统计")
    private var trafficWaveformCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("实时流量统计", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "累计 %.1f MB", vm.totalTrafficMB))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                    Text(formatRate(vm.uploadSpeedKBps))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                    Text(formatRate(vm.downloadSpeedKBps))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                Spacer()
            }

            TrafficSparklineCanvas(points: vm.trafficHistory)
                .frame(height: 68)
            HStack {
                Label(ByteCountFormatter.string(fromByteCount: vm.upTotal, countStyle: .file), systemImage: "arrow.up.circle").foregroundStyle(.orange)
                Spacer()
                Label(ByteCountFormatter.string(fromByteCount: vm.downTotal, countStyle: .file), systemImage: "arrow.down.circle").foregroundStyle(.blue)
                Spacer()
                Label(String(vm.activeConnections.count), systemImage: "link").foregroundStyle(.green)
            }.font(.caption.monospacedDigit())
        }
        .padding(14)
        .background(cardBackground)
    }

    private var quickPasteSocksSheet: some View {
        NavigationStack {
            Form {
                Section("粘贴静态住宅 SOCKS5 信息") {
                    TextField("格式: ip:端口:账号:密码 或 socks5://user:pass@ip:port", text: $quickPasteInput, axis: .vertical)
                        .lineLimit(3...5)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Button("从系统剪贴板读取") {
                        if let str = UIPasteboard.general.string {
                            quickPasteInput = str
                        }
                    }
                    Button("解析并填入当前住宅节点") {
                        if let parsed = Socks5EndpointModel.parseQuickString(quickPasteInput, fallbackName: vm.activeStaticName) {
                            let idx = currentStaticIndex
                            if vm.staticEndpoints.indices.contains(idx) {
                                vm.staticEndpoints[idx].server = parsed.server
                                vm.staticEndpoints[idx].port = parsed.port
                                vm.staticEndpoints[idx].username = parsed.username
                                vm.staticEndpoints[idx].password = parsed.password
                            } else {
                                vm.staticEndpoints.append(parsed)
                            }
                            vm.recompileConfiguration()
                            showQuickPasteSheet = false
                        } else {
                            vm.alertMessage = "未能识别格式，请使用 IP:端口:账号:密码 或 user:pass@ip:port"
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .navigationTitle("快速导入住宅 SOCKS5")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showQuickPasteSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(UIColor.secondarySystemGroupedBackground))
    }

    private func formatRate(_ kbps: Double) -> String {
        if kbps >= 1024 {
            return String(format: "%.2f MB/s", kbps / 1024.0)
        }
        return String(format: "%.1f KB/s", kbps)
    }
}

struct TrafficSparklineCanvas: View {
    let points: [TrafficPoint]

    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let maxVal = max(10.0, points.map { max($0.upBytesPerSec, $0.downBytesPerSec) }.max() ?? 10.0)
            let stepX = size.width / CGFloat(points.count - 1)

            var downPath = Path()
            var upPath = Path()

            for (i, pt) in points.enumerated() {
                let x = CGFloat(i) * stepX
                let yDown = size.height - CGFloat(pt.downBytesPerSec / maxVal) * (size.height - 6) - 3
                let yUp = size.height - CGFloat(pt.upBytesPerSec / maxVal) * (size.height - 6) - 3
                if i == 0 {
                    downPath.move(to: CGPoint(x: x, y: yDown))
                    upPath.move(to: CGPoint(x: x, y: yUp))
                } else {
                    downPath.addLine(to: CGPoint(x: x, y: yDown))
                    upPath.addLine(to: CGPoint(x: x, y: yUp))
                }
            }

            context.stroke(downPath, with: .color(.blue), lineWidth: 2)
            context.stroke(upPath, with: .color(.orange), lineWidth: 1.6)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(UIColor.tertiarySystemFill).opacity(0.6))
        )
    }
}
