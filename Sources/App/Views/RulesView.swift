import SwiftUI
import UniformTypeIdentifiers

struct LocalProfile: Identifiable, Codable {
    var id = UUID()
    var name = "新配置"
    var kind = ProfileKind.rules
    var yaml = ""
    var remote = ""
    var usage: String?
    var updated: Date?
    static var store: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("RuleProfiles.json")
    }
}

struct ProfileLibrary: Codable {
    let items: [LocalProfile]
    let active: UUID?
}

struct RulesView: View {
    @EnvironmentObject var vm: RelayViewModel
    @State private var search = ""
    @State private var regex = false
    @State private var exact = false
    @State private var sensitive = false
    @State private var updating = false
    @State private var draft = LocalProfile()
    func updateAll() async {
        guard !vm.isConnected && !vm.isTransitioning else { return }
        updating = true
        vm.isTransitioning = true
        defer { updating = false; vm.isTransitioning = false }
        var next = vm.profiles
        var count = 0
        var failed = [String]()
        for i in next.indices where !next[i].remote.isEmpty {
            do {
                let updated = try await SubscriptionInfo.fetch(next[i])
                guard vm.compile(updated.kind, updated.yaml) != nil else { failed.append(next[i].name); continue }
                next[i] = updated
                count += 1
            } catch { failed.append(next[i].name) }
        }
        guard !vm.isConnected else { return }
        do {
            try vm.saveProfiles(next, active: vm.selectedProfileID)
            vm.recompileConfiguration()
            vm.alertMessage = "已更新 \(count) 份远程配置。" + (failed.isEmpty ? "" : "以下配置更新失败，保留本地版本：" + failed.joined(separator: "、"))
        } catch { vm.alertMessage = error.localizedDescription }
    }
    @State private var editing = false

    private var matches: [Int] {
        if search.isEmpty { return Array(vm.ruleLines.indices) }
        let raw = regex ? search : NSRegularExpression.escapedPattern(for: search)
        let pattern = exact ? "(?<![\\p{L}\\d_])(?:\(raw))(?![\\p{L}\\d_])" : raw
        guard let re = try? NSRegularExpression(pattern: pattern, options: sensitive ? [] : [.caseInsensitive]) else { return [] }
        return vm.ruleLines.indices.filter {
            let text = vm.ruleLines[$0]
            return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    var body: some View {
        List {
            Section {
                if vm.profiles.contains(where: { !$0.remote.isEmpty }) {
                    Button(updating ? "更新中…" : "更新所有远程 YAML") { Task { await updateAll() } }
                        .disabled(vm.isConnected || vm.isTransitioning)
                }
                Button { vm.activate(nil) } label: {
                    HStack {
                        Label("默认规则", systemImage: "lock.shield")
                        Spacer()
                        if vm.activeProfile == .builtIn { Image(systemName: "checkmark.circle.fill") }
                    }
                }
                ForEach(vm.profiles) { item in
                    HStack {
                        Button { vm.activate(item) } label: {
                            VStack(alignment: .leading) {
                                Text(item.name).foregroundStyle(.primary)
                                Text(item.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                                if let usage = item.usage { Text(usage).font(.caption2).foregroundStyle(.secondary) }
                                if let date = item.updated { Text(date, style: .relative).font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                        Spacer()
                        if vm.selectedProfileID == item.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue) }
                        Button { draft = item; editing = true } label: {
                            Image(systemName: "square.and.pencil").padding(6)
                        }.accessibilityLabel("编辑配置")
                    }
                    .buttonStyle(.borderless)
                    .swipeActions {
                        if !updating && vm.selectedProfileID != item.id {
                            Button("删除", role: .destructive) {
                                do { try vm.saveProfiles(vm.profiles.filter { $0.id != item.id }, active: vm.selectedProfileID) }
                                catch { vm.alertMessage = error.localizedDescription }
                            }
                        }
                        Button("复制") {
                            draft = item
                            draft.id = UUID()
                            draft.name += " 副本"
                            editing = true
                        }.tint(.blue)
                    }
                }
                Button {
                    draft = LocalProfile()
                    editing = true
                } label: { Label("导入或编写 YAML", systemImage: "plus.circle.fill") }
            } header: { Text("当前配置 · \(vm.currentName)") }
            footer: {
                Text(vm.isConnected ? "断开连接后可切换配置。编辑不会改变正在运行的代理。" : "点按配置切换并回到规则模式。内置规则始终保留。")
            }
            if vm.routingMode != .rule {
                Button("正在使用\(vm.routingMode.title)模式，切回规则模式") { vm.routingMode = .rule }
            }
            Section {
                HStack {
                    TextField("搜索域名、类型或策略", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Menu {
                        Toggle("区分大小写", isOn: $sensitive)
                        Toggle("全字匹配", isOn: $exact)
                        Toggle("正则表达式", isOn: $regex)
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                }
                let found = matches
                if found.isEmpty { Text("无匹配规则，请检查搜索条件").foregroundStyle(.secondary) }
                ForEach(found, id: \.self) { i in
                    HStack(alignment: .top) {
                        Text("\(i+1)").foregroundStyle(.secondary).frame(minWidth: 25)
                        Text(vm.ruleLines[i]).textSelection(.enabled)
                    }.font(.caption.monospaced())
                }
            } header: { Text("匹配顺序 · 共 \(vm.ruleLines.count) 条") }
        }
        .navigationTitle("规则")
        .navigationDestination(isPresented: $editing) { ProfileEditor(item: draft) }
    }
}

struct ProfileEditor: View {
    @EnvironmentObject var vm: RelayViewModel
    @Environment(\.dismiss) private var dismiss
    @State var item: LocalProfile
    @State private var importing = false
    @State private var busy = false
    @State private var message = ""
    @FocusState private var focus: Bool

    var body: some View {
        Form {
            Section {
                TextField("配置名称", text: $item.name)
                Picker("内容", selection: $item.kind) {
                    Text("仅替换规则").tag(ProfileKind.rules)
                    Text("完整配置").tag(ProfileKind.full)
                }.pickerStyle(.segmented)
            } footer: {
                Text(item.kind == .rules ? "仅使用自定义 rules、rule-providers 和 sub-rules。节点与策略组沿用应用设置，不追加默认规则。" : "使用文件里的节点、策略组、DNS 和规则。端口、控制器、TUN 和代理模式由手机管理。仅导入可信来源。")
            }
            Section {
                Button { importing = true } label: { Label("从文件导入 .yaml / .yml", systemImage: "folder") }
                TextField("可选 · HTTPS 订阅地址", text: $item.remote)
                    .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !item.remote.isEmpty {
                    Button(busy ? "正在获取…" : "从链接更新草稿") { Task { await download() } }.disabled(busy)
                }
            }
            Section {
                PasteButton(payloadType: String.self) { strings in
                    if let text = strings.first { load(Data(text.utf8)) }
                }
                TextEditor(text: $item.yaml)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($focus).frame(minHeight: 270)
                HStack {
                    Button("检查格式") {
                        if let result = vm.compile(item.kind, item.yaml) {
                            message = "格式通过 · \(result.Rules?.count ?? 0) 条规则"
                        }
                    }
                    Spacer()
                    if item.yaml.isEmpty {
                        Button("插入示例") {
                            item.yaml = item.kind == .rules
                                ? "rules:\n  - DOMAIN-SUFFIX,example.org,DIRECT\n  - MATCH,🤖 AI 与住宅出口\n"
                                : "proxies: []\nproxy-groups:\n  - name: 出口\n    type: select\n    proxies: [DIRECT, REJECT]\nrules:\n  - MATCH,出口\n"
                        }
                    } else {
                        ShareLink(item: item.yaml) { Label("分享原文", systemImage: "square.and.arrow.up") }
                    }
                }.buttonStyle(.borderless)
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            } header: { Text("YAML · \(item.yaml.utf8.count) 字节") }
            footer: { Text("导入会替换当前草稿。配置可能包含账号密码，分享前请检查。") }
            Button("保存并使用") {
                vm.activate(item)
                if vm.selectedProfileID == item.id && vm.activeSource == item.yaml && vm.currentName == item.name && vm.activeProfile == item.kind { dismiss() }
            }.disabled(busy || vm.isConnected || vm.isTransitioning || item.name.trimmingCharacters(in: .whitespaces).isEmpty)
            if vm.isConnected { Text("请先在首页关闭代理，再保存并使用。").font(.footnote) }
        }
        .navigationTitle("编辑配置").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .keyboard) { Button("收起键盘") { focus = false } }
        }
        .onChange(of: item.yaml) { _ in message = "" }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                load(try file.read(upToCount: 4194305) ?? Data())
                if item.name == "新配置" { item.name = url.deletingPathExtension().lastPathComponent }
            } catch { message = error.localizedDescription }
        }
    }

    func load(_ data: Data) {
        guard data.count <= 4194304, let yaml = String(data: data, encoding: .utf8), !yaml.isEmpty else {
            message = "请选择 4 MB 以内、使用 UTF-8 编码的非空 YAML。"
            return
        }
        item.yaml = yaml
        if yaml.range(of: #"(?m)^(proxies|proxy-groups|proxy-providers)\s*:"#, options: .regularExpression) != nil { item.kind = .full }
    }

    func download() async {
        busy = true
        defer { busy = false }
        do {
            let updated = try await SubscriptionInfo.fetch(item)
            item = updated
            load(Data(updated.yaml.utf8))
        } catch { message = "获取失败，请检查 HTTPS 地址、网络和文件大小。" }
    }
}
