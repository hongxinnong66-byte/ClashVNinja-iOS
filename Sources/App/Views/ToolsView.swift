import SwiftUI

struct ToolsView: View {
    @EnvironmentObject var vm: RelayViewModel
    @AppStorage("cvn.theme") var theme = 0
    @AppStorage("cvn.logLevel") var logLevel = ""
    @AppStorage("cvn.dnsOverride") var overrideText = ""
    @AppStorage("cvn.unified") var unified = true
    @State private var dns = ""
    @State private var version = ""
    var body: some View {
        List {
            Section {
                NavigationLink { ProxiesAndSubsView() } label: { Label("订阅与静态 IP", systemImage: "tray.full") }
                NavigationLink { CoreLogView() } label: { Label("日志", systemImage: "list.bullet.rectangle") }
                NavigationLink { SiteTestsView() } label: { Label("网站测试与 IP 信息", systemImage: "safari") }
                NavigationLink { SpeedOptimizationView() } label: { Label("中转加速与 YAML 导出", systemImage: "bolt.shield") }
            }
            Section("设置") {
                Picker("外观", selection: $theme) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
                Toggle("本地代理后台音频", isOn: $vm.enableBackgroundKeepAlive)
                    .disabled(vm.isConnected)
                Picker("内核日志等级", selection: $logLevel) {
                    Text("配置默认").tag("")
                    ForEach(["debug", "info", "warning", "error", "silent"], id: \.self) { Text($0) }
                }.disabled(vm.isConnected)
                Toggle("统一延迟", isOn: $unified).disabled(vm.isConnected)
                DisclosureGroup(overrideText.isEmpty ? "DNS 覆写 · 未启用" : "DNS 覆写 · 已启用") {
                    Text("输入 DNS 段 YAML，保存后覆盖所有配置的 DNS。清空并保存可恢复。").font(.caption)
                    TextEditor(text: $dns).font(.caption.monospaced()).frame(minHeight: 142)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    HStack {
                        Button("示例") { dns = "nameserver:\n  - https://223.5.5.5/dns-query\n  - https://120.53.53.53/dns-query\nenhanced-mode: fake-ip\n" }
                        Spacer()
                        Button("清空") { dns = "" }
                        Spacer()
                        Button("保存") {
                            let previous = overrideText
                            overrideText = dns.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !vm.recompileConfiguration() { overrideText = previous }
                            else { vm.alertMessage = "DNS 设置已保存，将在下次启动时使用。" }
                        }
                    }.buttonStyle(.borderless)
                }.disabled(vm.isConnected || vm.isTransitioning)
                if vm.isConnected {
                    Button("重新加载当前配置") { Task { await vm.hotReloadRunningEngine() } }
                }
            }
            Section("Clash 信息") {
                LabeledContent("内核", value: version.isEmpty ? "Mihomo · 已内置" : version)
                LabeledContent("配置", value: vm.currentName)
                LabeledContent("规则数", value: String(vm.ruleLines.count))
                LabeledContent("HTTP / SOCKS5", value: "7890 / 1080")
                LabeledContent("系统", value: "iOS " + UIDevice.current.systemVersion)
                LabeledContent("应用版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("VPN 扩展", value: vm.extensionID == nil ? "未安装" : "已打包")
                if let id = vm.extensionID { Text(id).font(.caption.monospaced()).textSelection(.enabled) }
                Text("LiveContainer 内只能用本地代理。TUN 需独立安装 FullVPN，保留 PacketTunnel 扩展，主应用和扩展均须获得相应签名授权。").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("更多")
        .onAppear { dns = overrideText }
        .task(id: vm.isConnected) {
            version = ""
            if vm.isConnected, let data = try? await Controller.request("version"),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
               let v = obj["version"] as? String { version = "Mihomo " + v }
        }
    }
}

struct CoreLogView: View {
    struct Entry: Identifiable {
        let id = UUID()
        let time = Date()
        let level: String
        let text: String
    }
    @EnvironmentObject var vm: RelayViewModel
    @State private var entries: [Entry] = []
    @State private var query = ""
    @State private var level = "info"
    @State private var paused = false
    @State private var status = ""
    @State private var socket: URLSessionWebSocketTask?
    var body: some View {
        List {
            Section {
                Picker("级别", selection: $level) {
                    ForEach(["debug","info","warning","error"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                Text(vm.isConnected ? status : "请先启动代理").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entries.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(entry.time, style: .time)
                        Text(entry.level.uppercased()).foregroundColor(entry.level == "error" ? .red : .blue)
                    }.font(.caption2)
                    Text(entry.text).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("日志").searchable(text: $query, prompt: "搜索当前日志")
        .toolbar {
            Button(paused ? "继续" : "暂停") { paused.toggle() }
            Button("清空") { entries.removeAll() }
        }
        .task(id: "\(vm.isConnected)-\(level)-\(paused)") {
            socket?.cancel(with: .goingAway, reason: nil)
            guard vm.isConnected && !paused else { status = "已暂停"; return }
            let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:19786/logs?level=" + level)!)
            socket = task
            task.resume()
            status = "实时日志 · 仅在本页保留最近 300 条"
            do {
                while !Task.isCancelled {
                    let message = try await task.receive()
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let d): data = d
                    @unknown default: continue
                    }
                    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                          let text = json["payload"] as? String else { continue }
                    entries.insert(Entry(level: json["type"] as? String ?? "", text: text), at: 0)
                    if entries.count > 300 { entries.removeLast() }
                }
            } catch { if !Task.isCancelled && socket === task { status = "连接中断，暂停后继续可重试。" } }
        }
        .onDisappear { socket?.cancel(with: .goingAway, reason: nil) }
    }
}

struct SiteTestsView: View {
    @EnvironmentObject var vm: RelayViewModel
    @AppStorage("cvn.testSites") private var sites = "https://www.apple.com\nhttps://github.com\nhttps://www.google.com/generate_204\nhttps://www.youtube.com"
    @State private var input = ""
    @State private var results: [String:String] = [:]
    @State private var busy = false
    private var urls: [String] { sites.split(separator: "\n").map(String.init) }
    var body: some View {
        List {
            Section {
                Button(vm.isCheckingExitIP ? "检测中…" : "检测出口 IP") { Task { await vm.verifyExitResidentialIP() } }.disabled(vm.isCheckingExitIP || !vm.isConnected)
                if let info = vm.exitIPInfo {
                    LabeledContent("IP", value: info.ip).textSelection(.enabled)
                    LabeledContent("位置", value: [info.country,info.region,info.city].compactMap { $0 }.joined(separator:" · "))
                    LabeledContent("组织", value: info.org ?? "—")
                }
            } header: { Text("IP 信息") } footer: { Text("手动检测会通过本地代理访问 ipinfo.io。") }
            Section {
                Button("添加常用服务测试") {
                    var sitesToTest = urls
                    for site in ["https://www.bilibili.com","https://ani.gamer.com.tw","https://chatgpt.com","https://www.disneyplus.com","https://gemini.google.com","https://www.netflix.com"] where !sitesToTest.contains(site) {
                        sitesToTest.append(site)
                    }
                    sites = sitesToTest.joined(separator: "\n")
                }
                ForEach(urls, id: \.self) { site in
                    Button { Task { await test([site]) } } label: {
                        LabeledContent(URL(string: site)?.host ?? site, value: results[site] ?? "测试")
                    }.disabled(busy || !vm.isConnected)
                }.onDelete { indices in
                    var list = urls
                    list.remove(atOffsets: indices)
                    sites = list.joined(separator: "\n")
                }
                HStack {
                    TextField("https://example.org", text: $input).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("添加") {
                        guard let url = URL(string: input), url.scheme == "https", url.host != nil, url.user == nil, !urls.contains(input) else { vm.alertMessage = "请输入未添加的 HTTPS 网站"; return }
                        sites = (urls + [input]).joined(separator: "\n")
                        input = ""
                    }
                }
                Button("测试全部") { Task { await test(urls) } }.disabled(busy || !vm.isConnected)
            } header: { Text("网站测试") } footer: { Text("启动代理后点按测试。结果为经过当前策略的 HTTPS 请求耗时与状态码，不能证明地区或账号已解锁。") }
        }.navigationTitle("测试")
    }

    func test(_ list: [String]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.connectionProxyDictionary = ["HTTPEnable":1,"HTTPProxy":"127.0.0.1","HTTPPort":7890,"HTTPSEnable":1,"HTTPSProxy":"127.0.0.1","HTTPSPort":7890]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for site in list {
            guard vm.isConnected, let url = URL(string: site) else { break }
            results[site] = "测试中…"
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            let start = ProcessInfo.processInfo.systemUptime
            do {
                let (_, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                results[site] = "\(Int((ProcessInfo.processInfo.systemUptime - start)*1000)) ms · \(code)"
            } catch { results[site] = "失败" }
        }
    }
}
