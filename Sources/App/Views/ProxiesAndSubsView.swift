import SwiftUI

struct ProxiesAndSubsView: View {
    @EnvironmentObject private var vm: RelayViewModel
    @AppStorage("cvn.usage") var usage = ""
    @State private var draft = ""
    @State private var showManualSubEditor = false
    @State private var showAddStaticSheet = false
    @State private var newStatic = Socks5EndpointModel(name: "住宅IP-2", server: "", port: 443)

    var body: some View {
        List {
            Section {
                NavigationLink { RulesView() } label: {
                    Label("多配置与远程 YAML 订阅", systemImage: "square.stack")
                }
                if vm.activeProfile == .full { Text("当前使用完整 YAML，以下前置节点和住宅出口不参与该配置。").font(.caption).foregroundStyle(.orange) }
            }
            // 1. Airport Front-Hop Subscription Section
            Section {
                TextField("粘贴机场通用 Clash / V2Ray 订阅链接", text: $vm.subscriptionURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)

                HStack {
                    Button {
                        Task { await vm.updateSubscription() }
                    } label: {
                        HStack(spacing: 6) {
                            if vm.isTransitioning {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Image(systemName: "arrow.clockwise.icloud.fill")
                            }
                            Text("立即更新订阅")
                        }
                    }

                    Spacer()

                    Button("手动粘贴节点 / YAML") {
                        draft = vm.subscriptionRawContent
                        showManualSubEditor = true
                    }
                    .font(.caption.weight(.semibold))
                }.buttonStyle(.borderless)

                if !usage.isEmpty { Text(usage).font(.footnote).foregroundStyle(.secondary) }
                if let warning = vm.skippedNinjaWarning {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("1. 前置机场订阅 (跳板专线池)")
            } footer: {
                Text("私有 Ninja 请改用「开源协议订阅系统 → Clash 订阅」。支持标准 Clash.Meta (Mihomo) YAML 与 Base64 节点订阅（SS / Trojan / VLESS-Reality / VMess / Hysteria2 / AnyTLS）。更新时间：\(vm.subscriptionLastUpdated)")
            }

            // 2. Multiple Static Residential SOCKS5 Pool
            Section {
                ForEach(vm.staticEndpoints) { ep in
                    Button {
                        vm.selectStaticEndpoint(ep.name)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(ep.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if ep.name == vm.activeStaticName {
                                        Text("当前出口")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.blue.opacity(0.15)))
                                            .foregroundStyle(.blue)
                                    }
                                }
                                Text(ep.server.isEmpty ? "未填写服务器地址" : "\(ep.server):\(ep.port)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let ms = vm.nodeLatencies[ep.name] {
                                latencyBadge(ms)
                            }
                            if ep.name == vm.activeStaticName {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    guard vm.staticEndpoints.count > 1 else { return }
                    vm.staticEndpoints.remove(atOffsets: offsets)
                    if !vm.staticEndpoints.contains(where: { $0.name == vm.activeStaticName }) {
                        vm.activeStaticName = vm.staticEndpoints.first?.name ?? "静态住宅代理"
                    }
                    vm.recompileConfiguration()
                }

                Button {
                    newStatic = Socks5EndpointModel(
                        name: "静态住宅-\(vm.staticEndpoints.count + 1)",
                        server: "",
                        port: 443
                    )
                    showAddStaticSheet = true
                } label: {
                    Label("新增备用静态住宅 SOCKS5", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("2. 静态住宅 SOCKS5 出口列表")
            }

            // 3. Front-Hop Airport Nodes & Latency Test
            Section {
                ForEach(vm.frontHopNodes, id: \.self) { node in
                    Button {
                        vm.selectFrontHopNode(node)
                    } label: {
                        HStack {
                            Image(systemName: node == "🚀 自动最快专线" ? "sparkles" : "server.rack")
                                .foregroundStyle(node == vm.selectedFrontHop ? .blue : .secondary)
                                .font(.caption)
                            Text(node)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                            if let ms = vm.nodeLatencies[node] {
                                latencyBadge(ms)
                            }
                            if node == vm.selectedFrontHop {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("3. 选择前置跳板节点 (\(vm.frontHopNodes.count))")
                    Spacer()
                    Button {
                        Task { await vm.testAllLatencies() }
                    } label: {
                        HStack(spacing: 3) {
                            if vm.isTestingLatency {
                                ProgressView().scaleEffect(0.7)
                            } else {
                                Image(systemName: "speedometer")
                            }
                            Text("全节点测速")
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .navigationTitle("节点与订阅")
        .sheet(isPresented: $showManualSubEditor) {
            manualSubscriptionSheet
        }
        .sheet(isPresented: $showAddStaticSheet) {
            addStaticEndpointSheet
        }
    }

    private func latencyBadge(_ ms: Int) -> some View {
        let color: Color = ms < 180 ? .green : (ms < 400 ? .orange : .red)
        return Text("\(ms) ms")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }

    private var manualSubscriptionSheet: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Text("可直接粘贴 Clash YAML 配置全文，或每行一条 ss:// trojan:// vless:// hysteria2:// 节点链接：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)

                TextEditor(text: $draft)
                    .font(.caption.monospaced())
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(UIColor.secondarySystemBackground)))
                    .padding(.horizontal)
            }
            .padding(.vertical, 10)
            .navigationTitle("手动导入前置节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("解析并应用") {
                        showManualSubEditor = false
                        if vm.importFrontNodes(draft), vm.isConnected, vm.activeProfile != .full {
                            Task { await vm.hotReloadRunningEngine() }
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showManualSubEditor = false }
                }
            }
        }
    }

    private var addStaticEndpointSheet: some View {
        NavigationStack {
            Form {
                Section("住宅节点信息") {
                    TextField("备注名称", text: $newStatic.name)
                    TextField("服务器 IP 或域名", text: $newStatic.server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("端口", value: $newStatic.port, format: .number)
                        .keyboardType(.numberPad)
                    TextField("用户名 (可选)", text: $newStatic.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码 (可选)", text: $newStatic.password)
                }
                Section("高级选项") {
                    Toggle("启用 SOCKS5 TLS", isOn: $newStatic.tls)
                    Toggle("允许 UDP 转发 (大多数住宅 IP 不支持，建议关)", isOn: $newStatic.udp)
                }
            }
            .navigationTitle("添加静态住宅 SOCKS5")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddStaticSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !newStatic.server.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        vm.staticEndpoints.append(newStatic)
                        vm.activeStaticName = newStatic.name
                        vm.recompileConfiguration()
                        showAddStaticSheet = false
                    }
                }
            }
        }
    }
}
