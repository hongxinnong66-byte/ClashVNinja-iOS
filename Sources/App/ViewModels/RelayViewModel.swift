import Foundation
import NetworkExtension
import Combine
import UIKit
import NinjaCore

@MainActor
public final class RelayViewModel: ObservableObject {
    // MARK: - Persisted User Settings
    @Published public var subscriptionURL: String {
        didSet { saveDefaults() }
    }
    @Published public var subscriptionName: String {
        didSet { saveDefaults() }
    }
    @Published public var subscriptionRawContent: String {
        didSet { saveDefaults() }
    }
    @Published public var subscriptionLastUpdated: String {
        didSet { saveDefaults() }
    }

    @Published public var staticEndpoints: [Socks5EndpointModel] {
        didSet { saveEndpoints() }
    }
    @Published public var activeStaticName: String {
        didSet { saveDefaults() }
    }

    @Published public var routingMode: ProxyRoutingMode {
        didSet {
            saveDefaults()
            Task { await applyLiveModeOrReload() }
        }
    }
    @Published public var tunnelMode: EngineTunnelMode {
        didSet { saveDefaults() }
    }

    // Speed optimizations specifically curing Clash Mi / Shadowrocket SOCKS5 lag
    @Published public var blockQuicUDP: Bool {
        didSet { saveDefaults() }
    }
    @Published public var disableIPv6: Bool {
        didSet { saveDefaults() }
    }
    @Published public var enableTCPFast: Bool {
        didSet { saveDefaults() }
    }
    @Published public var enableAutoFastHop: Bool {
        didSet { saveDefaults() }
    }
    @Published public var customDirectText: String {
        didSet { saveDefaults() }
    }
    @Published public var customProxyText: String {
        didSet { saveDefaults() }
    }
    @Published public var enableBackgroundKeepAlive: Bool {
        didSet { saveDefaults() }
    }

    /// Detects whether PacketTunnel.appex is bundled (false in BariStore Free-Apple-ID / LiveContainer edition).
    public let hasBundledPacketTunnel: Bool

    // MARK: - Runtime State
    @Published public var isConnected: Bool = false
    @Published public var isTransitioning: Bool = false
    @Published public var statusText: String = "未连接"
    @Published public var alertMessage: String?

    @Published public var frontHopNodes: [String] = []
    @Published public var selectedFrontHop: String = "🚀 自动最快专线"
    @Published public var skippedNinjaWarning: String?
    @Published public var nodeLatencies: [String: Int] = [:]
    @Published public var isTestingLatency: Bool = false

    @Published public var compiledYAML: String = ""
    private var importedConfig = false
    private var frontGroup: String? = "⚡ 前置中转专线"
    @Published public var memoryAllocMB: Double = 0
    @Published public var uploadSpeedKBps: Double = 0
    @Published public var downloadSpeedKBps: Double = 0
    @Published public var totalTrafficMB: Double = 0
    @Published public var trafficHistory: [TrafficPoint] = []
    @Published public var activeConnections: [ActiveConnectionItem] = []

    @Published public var exitIPInfo: ExitIPCheckResult?
    @Published public var isCheckingExitIP: Bool = false

    private let defaults = UserDefaults.standard
    private var vpnManager: NETunnelProviderManager?
    private var vpnObserver: NSObjectProtocol?
    private var telemetryTimer: Timer?
    private var prevUploadTotal: Int64 = 0
    private var prevDownloadTotal: Int64 = 0
    private let controllerBaseURL = URL(string: "http://127.0.0.1:9090")!

    public init() {
        self.subscriptionURL = defaults.string(forKey: "cvn.subURL") ?? ""
        self.subscriptionName = defaults.string(forKey: "cvn.subName") ?? "机场前置订阅"
        self.subscriptionRawContent = defaults.string(forKey: "cvn.subRaw") ?? ""
        self.subscriptionLastUpdated = defaults.string(forKey: "cvn.subUpdated") ?? "尚未更新"

        if let data = defaults.data(forKey: "cvn.staticEndpoints"),
           let decoded = try? JSONDecoder().decode([Socks5EndpointModel].self, from: data),
           !decoded.isEmpty {
            self.staticEndpoints = decoded
        } else {
            self.staticEndpoints = [
                Socks5EndpointModel(name: "静态住宅代理", server: "", port: 443, username: "", password: "")
            ]
        }

        let plugInPath = Bundle.main.builtInPlugInsURL?.appendingPathComponent("PacketTunnel.appex").path ?? ""
        let hasTunnelExt = !plugInPath.isEmpty && FileManager.default.fileExists(atPath: plugInPath)
        self.hasBundledPacketTunnel = hasTunnelExt

        self.activeStaticName = defaults.string(forKey: "cvn.activeStatic") ?? "静态住宅代理"
        self.routingMode = ProxyRoutingMode(rawValue: defaults.string(forKey: "cvn.mode") ?? "rule") ?? .rule
        if hasTunnelExt {
            self.tunnelMode = EngineTunnelMode(rawValue: defaults.string(forKey: "cvn.tunnelMode") ?? "tun") ?? .packetTunnel
        } else {
            // BariStore (Free Apple ID) & LiveContainer edition automatically runs in zero-entitlement Local Proxy + Keep-Alive mode
            self.tunnelMode = .localProxy
        }

        self.blockQuicUDP = defaults.object(forKey: "cvn.blockQuic") as? Bool ?? true
        self.disableIPv6 = defaults.object(forKey: "cvn.disableIPv6") as? Bool ?? true
        self.enableTCPFast = defaults.object(forKey: "cvn.tcpFast") as? Bool ?? true
        self.enableAutoFastHop = defaults.object(forKey: "cvn.autoFastHop") as? Bool ?? true
        self.customDirectText = defaults.string(forKey: "cvn.customDirect") ?? ""
        self.customProxyText = defaults.string(forKey: "cvn.customProxy") ?? ""
        self.enableBackgroundKeepAlive = defaults.object(forKey: "cvn.bgKeepAlive") as? Bool ?? true

        // Seed empty waveform points
        let now = Date()
        self.trafficHistory = (0..<30).map { i in
            TrafficPoint(timestamp: now.addingTimeInterval(Double(i - 30)), upBytesPerSec: 0, downBytesPerSec: 0)
        }

        recompileConfiguration()
        if hasTunnelExt {
            observeVPNStatus()
            Task { await refreshVPNManagerState() }
        }
        startTelemetryLoop()
    }

    deinit {
        if let obs = vpnObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        telemetryTimer?.invalidate()
    }

    // MARK: - Persistence

    private func saveDefaults() {
        defaults.set(subscriptionURL, forKey: "cvn.subURL")
        defaults.set(subscriptionName, forKey: "cvn.subName")
        defaults.set(subscriptionRawContent, forKey: "cvn.subRaw")
        defaults.set(subscriptionLastUpdated, forKey: "cvn.subUpdated")
        defaults.set(activeStaticName, forKey: "cvn.activeStatic")
        defaults.set(routingMode.rawValue, forKey: "cvn.mode")
        defaults.set(tunnelMode.rawValue, forKey: "cvn.tunnelMode")
        defaults.set(blockQuicUDP, forKey: "cvn.blockQuic")
        defaults.set(disableIPv6, forKey: "cvn.disableIPv6")
        defaults.set(enableTCPFast, forKey: "cvn.tcpFast")
        defaults.set(enableAutoFastHop, forKey: "cvn.autoFastHop")
        defaults.set(customDirectText, forKey: "cvn.customDirect")
        defaults.set(customProxyText, forKey: "cvn.customProxy")
        defaults.set(enableBackgroundKeepAlive, forKey: "cvn.bgKeepAlive")
    }

    private func saveEndpoints() {
        if let data = try? JSONEncoder().encode(staticEndpoints) {
            defaults.set(data, forKey: "cvn.staticEndpoints")
        }
    }

    // MARK: - Subscription Fetcher

    public func updateSubscription() async {
        let trimmed = subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            alertMessage = "请输入有效的 http/https 机场订阅链接，或直接在下方粘贴 Clash YAML / 节点链接。"
            return
        }

        isTransitioning = true
        defer { isTransitioning = false }

        do {
            let content = try await SubscriptionHTTPClient.shared.fetchSubscription(from: url)

            let previous = subscriptionRawContent
            subscriptionRawContent = content
            guard recompileConfiguration() else {
                subscriptionRawContent = previous
                return
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            subscriptionLastUpdated = formatter.string(from: Date())

            if isConnected {
                await hotReloadRunningEngine()
            }
        } catch {
            alertMessage = "更新订阅失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Go Core Relay YAML Compilation

    @discardableResult
    public func recompileConfiguration() -> Bool {
        let endpointsDTO = staticEndpoints.map {
            GoSocks5DTO(
                name: $0.name,
                server: $0.server,
                port: $0.port,
                username: $0.username,
                password: $0.password,
                tls: $0.tls,
                skipCertVerify: $0.skipCertVerify,
                udp: $0.udp
            )
        }

        let req = GoRelayBuildRequestDTO(
            mode: routingMode.rawValue,
            mixedPort: 7890,
            socksPort: 1080,
            controllerAddr: "127.0.0.1:9090",
            controllerSecret: "",
            subscriptionRaw: subscriptionRawContent,
            staticEndpoints: endpointsDTO,
            activeStaticName: activeStaticName,
            blockQuicUDP: blockQuicUDP,
            disableIPv6: disableIPv6,
            enableTCPFast: enableTCPFast,
            enableAutoFastHop: enableAutoFastHop,
            customDirectText: customDirectText,
            customProxyText: customProxyText
        )

        guard let reqData = try? JSONEncoder().encode(req),
              let reqString = String(data: reqData, encoding: .utf8) else {
            return false
        }

        let respJSON = NinjacoreCompileRelayJSON(reqString)
        guard let respData = respJSON.data(using: .utf8),
              let resp = try? JSONDecoder().decode(GoRelayBuildResponseDTO.self, from: respData) else {
            alertMessage = "内核配置编译器返回格式异常"
            return false
        }

        if !resp.ok {
            alertMessage = "生成中转配置失败：\(resp.error ?? "未知错误")"
            return false
        }

        importedConfig = resp.importedConfig == true
        frontGroup = importedConfig ? resp.frontGroup : "⚡ 前置中转专线"
        let valid = resp.validNodeNames ?? []
        var choices: [String] = []
        if !importedConfig && enableAutoFastHop && !valid.isEmpty {
            choices.append("🚀 自动最快专线")
        }
        choices.append(contentsOf: valid)
        if choices.isEmpty && !importedConfig {
            choices.append("DIRECT")
        }
        self.frontHopNodes = choices
        if !choices.contains(selectedFrontHop) {
            selectedFrontHop = choices.first ?? "DIRECT"
        }

        if let skipped = resp.skippedNinjaNodes, !skipped.isEmpty {
            skippedNinjaWarning = "检测到 \(skipped.count) 个闭源私有 type: ninja 节点已自动跳过。请使用机场后台提供的「通用 Clash / Mihomo / Shadowrocket 订阅链接」作为前置节点源。"
        } else {
            skippedNinjaWarning = nil
        }

        self.compiledYAML = resp.generatedConfigYAML ?? ""

        // Persist compiled config to shared working directory as backup
        let dir = AppGroupHelper.workingDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? self.compiledYAML.write(to: dir.appendingPathComponent("compiled_relay.yaml"), atomically: true, encoding: .utf8)
        return true
    }

    // MARK: - Start / Stop Proxy Engine

    public func toggleConnection() {
        Task {
            if isConnected {
                await stopEngine()
            } else {
                await startEngine()
            }
        }
    }

    public func startEngine() async {
        guard recompileConfiguration(), !compiledYAML.isEmpty else {
            return
        }

        let validStatic = staticEndpoints.contains { !$0.server.trimmingCharacters(in: .whitespaces).isEmpty && $0.port > 0 }
        if !importedConfig && !validStatic {
            alertMessage = "请先在首页「静态住宅 SOCKS5」卡片填写住宅 IP 地址与端口。"
            return
        }

        isTransitioning = true
        defer { isTransitioning = false }

        switch tunnelMode {
        case .packetTunnel:
            await startSystemPacketTunnel()
        case .localProxy:
            startLocalForegroundProxy()
        }
    }

    public func stopEngine() async {
        isTransitioning = true
        defer { isTransitioning = false }

        BackgroundKeepAliveService.shared.stop()
        if NinjacoreIsRunning() {
            NinjacoreStopEngine()
        }
        if let manager = vpnManager, manager.connection.status != .disconnected && manager.connection.status != .invalid {
            manager.connection.stopVPNTunnel()
        }
        isConnected = false
        statusText = "已停止"
        uploadSpeedKBps = 0
        downloadSpeedKBps = 0
    }

    private func startLocalForegroundProxy() {
        let workDir = AppGroupHelper.workingDirectoryURL.path
        let err = NinjacoreStartEngine(workDir, compiledYAML, 0)
        if !err.isEmpty {
            alertMessage = "本地代理启动失败：\(err)"
            isConnected = false
            statusText = "启动失败"
        } else {
            BackgroundKeepAliveService.shared.start(keepAliveAudio: enableBackgroundKeepAlive)
            isConnected = true
            statusText = enableBackgroundKeepAlive
                ? "后台常驻运行中 (PAC :7899 / HTTP :7890 / SOCKS5 :1080)"
                : "本地代理运行中 (HTTP :7890 / SOCKS5 :1080)"
            Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !importedConfig, let frontGroup {
                    await selectProxyInMihomo(group: frontGroup, target: selectedFrontHop)
                }
                if !importedConfig {
                    await selectProxyInMihomo(group: "🤖 AI 与住宅出口", target: activeStaticName)
                }
            }
        }
    }

    private func startSystemPacketTunnel() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            let manager = managers.first ?? NETunnelProviderManager()

            let proto = NETunnelProviderProtocol()
            let mainBundleID = Bundle.main.bundleIdentifier ?? "com.clashvninja.ios"
            proto.providerBundleIdentifier = "\(mainBundleID).PacketTunnel"
            proto.serverAddress = "Clash V-Ninja SOCKS5 Relay"
            // Pass compiled YAML directly in providerConfiguration so re-signed IPAs work even without App Groups!
            proto.providerConfiguration = [
                "configYAML": compiledYAML,
                "updatedAt": Date().timeIntervalSince1970
            ]

            manager.protocolConfiguration = proto
            manager.localizedDescription = "Clash V-Ninja Residential Relay"
            manager.isEnabled = true

            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            self.vpnManager = manager

            try manager.connection.startVPNTunnel(options: [
                "configYAML": compiledYAML as NSString
            ])
            statusText = "正在启动 TUN 虚拟网卡..."

            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if !importedConfig, let frontGroup {
                    await selectProxyInMihomo(group: frontGroup, target: selectedFrontHop)
                }
                if !importedConfig {
                    await selectProxyInMihomo(group: "🤖 AI 与住宅出口", target: activeStaticName)
                }
            }
        } catch {
            alertMessage = """
            无法创建/启动 iOS VPN 虚拟网卡扩展：\(error.localizedDescription)

            提示：免费个人 Apple ID 签名不包含 NetworkExtension 权限。
            • 若使用巨魔 TrollStore 或付费开发者证书签名，请检查描述文件已勾选 Packet Tunnel 权限；
            • 若仅使用免费 Apple ID 自签，请切换为「本地代理模式 (免扩展)」，并在系统 Wi-Fi 代理中填入 127.0.0.1:7890。
            """
        }
    }

    // MARK: - Live Hot-Reload & Node Switching

    public func selectFrontHopNode(_ nodeName: String) {
        selectedFrontHop = nodeName
        Task {
            guard let frontGroup else { return }
            await selectProxyInMihomo(group: frontGroup, target: nodeName)
        }
    }

    public func selectStaticEndpoint(_ endpointName: String) {
        activeStaticName = endpointName
        recompileConfiguration()
        Task {
            if isConnected && !importedConfig {
                await selectProxyInMihomo(group: "🤖 AI 与住宅出口", target: endpointName)
            }
        }
    }

    public func hotReloadRunningEngine() async {
        guard recompileConfiguration(), isConnected else { return }

        if tunnelMode == .localProxy && NinjacoreIsRunning() {
            let err = NinjacoreReloadEngine(compiledYAML, 0)
            if !err.isEmpty {
                alertMessage = "热重载失败：\(err)"
            }
            return
        }

        if let session = vpnManager?.connection as? NETunnelProviderSession {
            let cmd = TunnelIPCRequest(action: "reload", configYAML: compiledYAML)
            if let payload = try? JSONEncoder().encode(cmd) {
                do {
                    guard let data = try await sendTunnelMessage(session: session, data: payload) else {
                        alertMessage = "热重载失败：隧道未返回结果"
                        return
                    }
                    let response = try JSONDecoder().decode(TunnelIPCResponse.self, from: data)
                    if !response.ok { alertMessage = "热重载失败：\(response.message)" }
                } catch {
                    alertMessage = "热重载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func applyLiveModeOrReload() async {
        guard recompileConfiguration(), isConnected else { return }
        // Fast PATCH /configs via Mihomo REST controller
        guard let url = URL(string: "/configs", relativeTo: controllerBaseURL) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["mode": routingMode.rawValue])
        _ = try? await URLSession.shared.data(for: req)
    }

    private func selectProxyInMihomo(group: String, target: String) async {
        guard isConnected else { return }
        let encodedGroup = group.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? group
        guard let url = URL(string: "http://127.0.0.1:9090/proxies/\(encodedGroup)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 3
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": target])
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Latency & Exit Residential IP Verification

    public func testAllLatencies() async {
        guard isConnected else {
            alertMessage = "请先开启代理开关，再执行真实链路测速。"
            return
        }
        isTestingLatency = true
        defer { isTestingLatency = false }

        var targets = frontHopNodes.filter { $0 != "DIRECT" && $0 != "🚀 自动最快专线" }
        targets.append(contentsOf: staticEndpoints.map(\.name))

        await withTaskGroup(of: (String, Int?).self) { group in
            for name in targets {
                group.addTask {
                    let ms = await Self.measureNodeDelay(name: name)
                    return (name, ms)
                }
            }
            for await (name, ms) in group {
                if let ms = ms {
                    nodeLatencies[name] = ms
                }
            }
        }
    }

    private nonisolated static func measureNodeDelay(name: String) async -> Int? {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let urlStr = "http://127.0.0.1:9090/proxies/\(encoded)/delay?timeout=4500&url=http://www.gstatic.com/generate_204"
        guard let url = URL(string: urlStr) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "GET"
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let delay = json["delay"] as? Int, delay > 0 else {
            return nil
        }
        return delay
    }

    public func verifyExitResidentialIP() async {
        guard isConnected else {
            alertMessage = "请先启动代理后再检测出口住宅 IP。"
            return
        }
        isCheckingExitIP = true
        defer { isCheckingExitIP = false }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        // Route explicitly via local Mihomo Mixed Port 127.0.0.1:7890 so it works in BOTH TUN mode and Local Proxy mode!
        config.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 1,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: 7890,
            "HTTPSProxy": "127.0.0.1",
            "HTTPSPort": 7890
        ]
        let session = URLSession(configuration: config)
        guard let url = URL(string: "https://ipinfo.io/json") else { return }

        do {
            let (data, _) = try await session.data(from: url)
            let result = try JSONDecoder().decode(ExitIPCheckResult.self, from: data)
            self.exitIPInfo = result
        } catch {
            alertMessage = "出口 IP 检测超时，请确认前置节点与静态住宅 SOCKS5 账密均有效：\(error.localizedDescription)"
        }
    }

    // MARK: - VPN Status & Telemetry Loop

    private func observeVPNStatus() {
        vpnObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let conn = notification.object as? NEVPNConnection else { return }
            Task { @MainActor in
                self.applyVPNStatus(conn.status)
            }
        }
    }

    private func refreshVPNManagerState() async {
        if let managers = try? await NETunnelProviderManager.loadAllFromPreferences(),
           let first = managers.first {
            self.vpnManager = first
            applyVPNStatus(first.connection.status)
        }
    }

    private func applyVPNStatus(_ status: NEVPNStatus) {
        if tunnelMode == .localProxy && NinjacoreIsRunning() {
            return
        }
        switch status {
        case .connected:
            isConnected = true
            statusText = "TUN 虚拟网卡已启用"
        case .connecting:
            isTransitioning = true
            statusText = "正在建立链式隧道..."
        case .reasserting:
            statusText = "网络切换重连中..."
        case .disconnecting:
            statusText = "正在断开..."
        case .disconnected, .invalid:
            if !NinjacoreIsRunning() {
                isConnected = false
                statusText = "未连接"
            }
        @unknown default:
            break
        }
    }

    private func startTelemetryLoop() {
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.pollTelemetry()
            }
        }
    }

    private func pollTelemetry() async {
        guard isConnected else {
            appendTrafficSample(up: 0, down: 0)
            return
        }

        // 1. Poll Mihomo /connections for byte totals & active stream list
        if let url = URL(string: "http://127.0.0.1:9090/connections") {
            var req = URLRequest(url: url, timeoutInterval: 1.2)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let snap = try? JSONDecoder().decode(ConnectionsSnapshot.self, from: data) {
                if prevUploadTotal > 0 || prevDownloadTotal > 0 {
                    let dUp = max(0, Double(snap.uploadTotal - prevUploadTotal)) / 1.5
                    let dDown = max(0, Double(snap.downloadTotal - prevDownloadTotal)) / 1.5
                    uploadSpeedKBps = dUp / 1024.0
                    downloadSpeedKBps = dDown / 1024.0
                    appendTrafficSample(up: uploadSpeedKBps, down: downloadSpeedKBps)
                }
                prevUploadTotal = snap.uploadTotal
                prevDownloadTotal = snap.downloadTotal
                totalTrafficMB = Double(snap.uploadTotal + snap.downloadTotal) / (1024.0 * 1024.0)
                activeConnections = Array((snap.connections ?? []).prefix(40))
            }
        }

        // 2. Poll memory stats
        if tunnelMode == .localProxy && NinjacoreIsRunning() {
            let memStr = NinjacoreGetMemoryStatsJSON()
            if let data = memStr.data(using: .utf8),
               let stats = try? JSONDecoder().decode(GoMemoryStatsDTO.self, from: data) {
                memoryAllocMB = stats.sysMB
            }
        } else if let session = vpnManager?.connection as? NETunnelProviderSession {
            let cmd = TunnelIPCRequest(action: "status")
            if let payload = try? JSONEncoder().encode(cmd),
               let respData = try? await sendTunnelMessage(session: session, data: payload),
               let resp = try? JSONDecoder().decode(TunnelIPCResponse.self, from: respData),
               let mem = resp.memory {
                memoryAllocMB = mem.sysMB
            }
        }
    }

    private func appendTrafficSample(up: Double, down: Double) {
        var next = trafficHistory
        next.append(TrafficPoint(timestamp: Date(), upBytesPerSec: up, downBytesPerSec: down))
        if next.count > 36 {
            next.removeFirst(next.count - 36)
        }
        trafficHistory = next
    }

    private func sendTunnelMessage(session: NETunnelProviderSession, data: Data) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try session.sendProviderMessage(data) { response in
                    continuation.resume(returning: response)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
