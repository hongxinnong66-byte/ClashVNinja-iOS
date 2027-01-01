import SwiftUI
import UIKit

// MARK: - Live Connections Tab
struct ActiveConnectionsView: View {
    @EnvironmentObject private var vm: RelayViewModel

    @State private var query = ""
    @State private var confirmClose = false
    @State private var order = 0
    @State private var paused = false
    @State private var frozen: [ActiveConnectionItem] = []
    @State private var frozenRates: [String:[Double]] = [:]
    private func speed(_ item: ActiveConnectionItem, _ index: Int) -> Double {
        (paused ? frozenRates : vm.rates)[item.id]?[index] ?? 0
    }
    private var visible: [ActiveConnectionItem] {
        let items = (paused ? frozen : vm.activeConnections).filter {
            query.isEmpty || [$0.metadata.host, $0.metadata.destinationIP, $0.metadata.network, $0.rule, $0.chains.joined(separator: " ")].joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        if order == 1 { return items.sorted { $0.download > $1.download } }
        if order == 2 { return items.sorted { $0.upload > $1.upload } }
        if order >= 3 { return items.sorted { speed($0,order-3) > speed($1,order-3) } }
        return items.sorted { $0.start > $1.start }
    }
    func close(_ id: String = "") {
        Task {
            do { _ = try await Controller.request(id.isEmpty ? "connections" : "connections/" + id, method: "DELETE") }
            catch { vm.alertMessage = "断开失败，请刷新后重试。" }
        }
    }

    var body: some View {
        Group {
            if !vm.isConnected {
                ConnectionPlaceholder(
                    "代理未启动",
                    systemImage: "bolt.slash.circle",
                    description: Text("开启首页 TUN 虚拟网卡或本地代理后，此处实时显示每条请求的链式路由轨迹。")
                )
            } else if !paused && vm.activeConnections.isEmpty {
                ConnectionPlaceholder(
                    "暂无活跃连接",
                    systemImage: "network",
                    description: Text("打开 Safari 或 ChatGPT 发送请求即可实时观测链式转发。")
                )
            } else {
                List(visible) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(item.metadata.host.isEmpty ? item.metadata.destinationIP : item.metadata.host)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(item.metadata.network.uppercased()):\(item.metadata.destinationPort)")
                                .font(.caption2.monospaced().weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.blue.opacity(0.12)))
                                .foregroundStyle(.blue)
                        }

                        Text(String(format: "↑ %.1f KB/s   ↓ %.1f KB/s", speed(item,1)/1024, speed(item,0)/1024))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.blue)
                        Text("链路: \(item.chains.reversed().joined(separator: " → "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack {
                            Text("规则: \(item.rule)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("↑\(formatBytes(item.upload))  ↓\(formatBytes(item.download))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .swipeActions { Button("断开", role: .destructive) { close(item.id) } }
                    .contextMenu {
                        Button("复制目标地址") { UIPasteboard.general.string = item.metadata.host.isEmpty ? item.metadata.destinationIP : item.metadata.host }
                        Button("复制链路") { UIPasteboard.general.string = item.chains.reversed().joined(separator: " → ") }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "域名、IP、协议、规则或节点")
        .toolbar {
            Menu {
                Picker("排序", selection: $order) {
                    Text("最新").tag(0)
                    Text("下载量").tag(1)
                    Text("上传量").tag(2)
                    Text("下载速度").tag(3)
                    Text("上传速度").tag(4)
                }
                Button(paused ? "继续刷新" : "暂停刷新") { frozen = vm.activeConnections; frozenRates = vm.rates; paused.toggle() }
                Button("断开全部", role: .destructive) { confirmClose = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .disabled(!vm.isConnected)
        }
        .onChange(of: vm.isConnected) { _ in paused = false; frozen = [] }
        .confirmationDialog("断开全部连接？", isPresented: $confirmClose) {
            Button("断开全部（包括筛选外的连接）", role: .destructive) { close() }
        }
        .navigationTitle("活跃连接 (\(vm.activeConnections.count))")
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes >= 1_048_576 {
            return String(format: "%.1fMB", Double(bytes) / 1_048_576.0)
        }
        return String(format: "%.1fKB", Double(bytes) / 1024.0)
    }
}

// MARK: - Residential SOCKS5 Speed Optimization & YAML Export Tab
struct SpeedOptimizationView: View {
    @EnvironmentObject private var vm: RelayViewModel
    @State private var showYAMLPreview = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { vm.blockQuicUDP },
                    set: { vm.blockQuicUDP = $0; triggerApply() }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("拦截 QUIC (UDP 443) 黑洞超时")
                            .font(.subheadline.weight(.semibold))
                        Text("核心提速！静态住宅 SOCKS5 不支持 UDP，开启后 Safari / ChatGPT 无需苦等 5 秒 QUIC 超时，0ms 秒切 TCP 443")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { vm.disableIPv6 },
                    set: { vm.disableIPv6 = $0; triggerApply() }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("阻断 IPv6 双栈探测卡顿")
                            .font(.subheadline.weight(.semibold))
                        Text("消除 iPhone 向仅支持 IPv4 的住宅 SOCKS5 发起 AAAA 请求造成的卡顿与漏流")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { vm.enableTCPFast },
                    set: { vm.enableTCPFast = $0; triggerApply() }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("TCP 并发握手")
                            .font(.subheadline.weight(.semibold))
                        Text("启用 Mihomo tcp-concurrent，多 IP 目标并发选最快握手通道")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { vm.enableAutoFastHop },
                    set: { vm.enableAutoFastHop = $0; triggerApply() }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("启用「自动最快专线」前置组")
                            .font(.subheadline.weight(.semibold))
                        Text("自动测速筛选延迟最低的机场专线作为 SOCKS5 前置跳板，掉线自动无感切换")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("针对静态住宅 SOCKS5 中转专项加速")
            } footer: {
                Text("以上四项优化配合 Fake-IP 本地 0-RTT DNS 分流，专门解决 Clash Mi 与 Shadowrocket 代理链首屏慢、发消息转圈的问题。")
            }

            Section("自定义强制走住宅出口域名 (每行一个)") {
                TextEditor(text: Binding(
                    get: { vm.customProxyText },
                    set: { vm.customProxyText = $0; vm.recompileConfiguration() }
                ))
                .font(.caption.monospaced())
                .frame(minHeight: 68)
            }

            Section("自定义国内直连域名 (每行一个)") {
                TextEditor(text: Binding(
                    get: { vm.customDirectText },
                    set: { vm.customDirectText = $0; vm.recompileConfiguration() }
                ))
                .font(.caption.monospaced())
                .frame(minHeight: 68)
            }

            Section("生成的 Mihomo 链式配置") {
                Button {
                    vm.recompileConfiguration()
                    showYAMLPreview = true
                } label: {
                    Label("查看 / 复制完整链式 YAML 配置", systemImage: "doc.text.magnifyingglass")
                }

                Button {
                    vm.recompileConfiguration()
                    UIPasteboard.general.string = vm.compiledYAML
                    vm.alertMessage = "已复制优化后的 Mihomo 链式 YAML 配置到剪贴板！"
                } label: {
                    Label("一键复制 YAML（也可导入其它 Mihomo 客户端）", systemImage: "doc.on.doc")
                }
            }
        }
        .navigationTitle("中转加速")
        .sheet(isPresented: $showYAMLPreview) {
            NavigationStack {
                ScrollView {
                    Text(vm.compiledYAML)
                        .font(.caption2.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle("compiled_relay.yaml")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("复制") {
                            UIPasteboard.general.string = vm.compiledYAML
                            showYAMLPreview = false
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showYAMLPreview = false }
                    }
                }
            }
        }
    }

    private func triggerApply() {
        vm.recompileConfiguration()
        Task { await vm.hotReloadRunningEngine() }
    }
}

private struct ConnectionPlaceholder: View {
    let title: String
    let icon: String
    let detail: Text
    init(_ title: String, systemImage: String, description: Text) {
        self.title = title
        self.icon = systemImage
        self.detail = description
    }
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            detail.foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding()
    }
}
