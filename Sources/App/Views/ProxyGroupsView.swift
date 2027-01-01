import SwiftUI

struct PolicyGroup: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let type: String
    let now: String?
    let all: [String]?
    let alive: Bool?
    let history: [Sample]?
    struct Sample: Decodable { let delay: Int? }
}

struct ProxyGroupsView: View {
    @EnvironmentObject var vm: RelayViewModel
    @State private var nodes: [String:PolicyGroup] = [:]
    @State private var selected = ""
    @State private var query = ""
    @State private var sort = 0
    @State private var error = ""
    @AppStorage("cvn.delayURL") var delayURL = "https://www.gstatic.com/generate_204"
    @AppStorage("cvn.nodeCompact") var compact = false
    @State private var testing = false

    private struct Response: Decodable { let proxies: [String:PolicyGroup] }
    var groups: [String] {
        nodes.values.filter { !($0.all ?? []).isEmpty }.map(\.name).sorted()
    }
    var choices: [String] {
        let items = (nodes[selected]?.all ?? []).filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        if sort == 1 { return items.sorted() }
        if sort == 2 { return items.sorted { (delay($0) ?? Int.max) < (delay($1) ?? Int.max) } }
        return items
    }
    func delay(_ name: String) -> Int? {
        let value = vm.nodeLatencies[name] ?? nodes[name]?.history?.last?.delay ?? 0
        return value > 0 ? value : nil
    }
    var body: some View {
        List {
            Section {
                Picker("模式", selection: $vm.routingMode) {
                    ForEach(ProxyRoutingMode.allCases) { mode in Text(mode.title).tag(mode) }
                }.pickerStyle(.segmented)
                NavigationLink { ProxiesAndSubsView() } label: { Label("订阅与静态 IP", systemImage: "tray.full") }
                NavigationLink { RulesView() } label: { LabeledContent("配置", value: vm.currentName) }
            }
            if vm.isConnected {
                Section {
                    Picker("代理组", selection: $selected) {
                        ForEach(groups, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("排序", selection: $sort) {
                        Text("默认").tag(0)
                        Text("名称").tag(1)
                        Text("延迟").tag(2)
                    }.pickerStyle(.segmented)
                    DisclosureGroup("测速与节点显示") {
                        TextField("延迟测试链接", text: $delayURL)
                            .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("恢复默认测速地址") { delayURL = "https://www.gstatic.com/generate_204" }
                        Toggle("隐藏节点详情", isOn: $compact)
                    }
                    Button(testing ? "测速中…" : "测试本组延迟") { Task { await test(choices) } }
                        .disabled(testing || choices.isEmpty)
                    if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                } footer: {
                    Text("点按选择策略，左滑可单独测速。自动组由内核管理。")
                }
                Section(nodes[selected]?.type ?? "节点") {
                    ForEach(choices, id: \.self) { name in
                        Button {
                            Task {
                                await vm.selectProxyInMihomo(group: selected, target: name)
                                await refresh()
                                if nodes[selected]?.now == name {
                                    if selected == "⚡ 前置中转专线" { vm.selectedFrontHop = name }
                                    if selected == "🤖 AI 与住宅出口" && vm.staticEndpoints.contains(where: { $0.name == name }) { vm.activeStaticName = name }
                                }
                            }
                        } label: {
                            HStack {
                                Image(systemName: nodes[selected]?.now == name ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading) {
                                    Text(name).foregroundStyle(.primary)
                                    if !compact { Text(nodes[name]?.type ?? "").font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if let ms = delay(name) {
                                    Text("\(ms) ms").font(.caption.monospacedDigit()).foregroundColor(ms < 300 ? .green : .orange)
                                } else if vm.nodeLatencies[name] == 0 || nodes[name]?.alive == false {
                                    Text("超时").font(.caption).foregroundStyle(.red)
                                }
                            }
                        }.disabled(nodes[selected]?.type.lowercased() != "selector")
                        .swipeActions { Button("测速") { Task { await test([name]) } }.tint(.blue) }
                    }
                }
            } else {
                Section("代理组") {
                    ForEach(vm.activeProfile == .full ? vm.groupNames : ["⚡ 前置中转专线","🤖 AI 与住宅出口","📲 Telegram 通讯"], id: \.self) { Text($0) }
                    Text("启动后可查看实时节点、切换策略并测速。").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("代理")
        .searchable(text: $query, prompt: "搜索节点")
        .onChange(of: vm.routingMode) { mode in
            if mode == .global && groups.contains("GLOBAL") { selected = "GLOBAL" }
        }
        .refreshable { await refresh() }
        .task(id: vm.isConnected) {
            while vm.isConnected && !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func refresh() async {
        guard vm.isConnected else { return }
        do {
            let data = try await Controller.request("proxies")
            nodes = try JSONDecoder().decode(Response.self, from: data).proxies
            if !groups.contains(selected) {
                selected = vm.routingMode == .global && groups.contains("GLOBAL") ? "GLOBAL" : (groups.first(where: { $0 != "GLOBAL" }) ?? "GLOBAL")
            }
            error = ""
        } catch { self.error = "暂时无法读取策略组，请下拉刷新。" }
    }
    func test(_ names: [String]) async {
        guard !testing else { return }
        guard let url = URL(string: delayURL), let scheme = url.scheme, ["http","https"].contains(scheme), url.host != nil else { error = "请检查测速地址"; return }
        testing = true
        defer { testing = false }
        for i in stride(from: 0, to: names.count, by: 5) {
            guard vm.isConnected, !Task.isCancelled else { return }
            await withTaskGroup(of: (String, Int).self) { group in
                for name in names[i..<min(names.count,i+5)] {
                    group.addTask { (name, await RelayViewModel.measureNodeDelay(name: name) ?? 0) }
                }
                for await (name, ms) in group { vm.nodeLatencies[name] = ms }
            }
        }
    }
}

enum Controller {
    static func request(_ path: String, method: String = "GET") async throws -> Data {
        guard let url = URL(string: "http://127.0.0.1:19786/" + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = method
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }
}
