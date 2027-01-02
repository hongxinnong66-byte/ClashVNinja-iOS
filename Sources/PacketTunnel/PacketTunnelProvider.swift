import Foundation
import NetworkExtension
import NinjaCore

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var activeTunFd: Int = -1
    private var memoryWatchdog: DispatchSourceTimer?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let configYAML = resolveConfigYAML(options: options), !configYAML.isEmpty else {
            completionHandler(makeError("未找到中转 YAML 配置，请先在 App 首页填写静态住宅 SOCKS5 并点击启动。"))
            return
        }

        let settings = buildNetworkSettings()
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                completionHandler(error)
                return
            }

            let rawFd = CVNFindTunnelFileDescriptor(self.packetFlow)
            guard rawFd > 0 else {
                completionHandler(self.makeError("无法获取 iOS utun 虚拟网卡文件描述符 (fd = \(rawFd))"))
                return
            }
            self.activeTunFd = Int(rawFd)

            let workDir = AppGroupHelper.workingDirectoryURL.path
            let errStr = NinjacoreStartEngine(workDir, configYAML, self.activeTunFd)
            if !errStr.isEmpty {
                completionHandler(self.makeError("Mihomo 内核启动失败: \(errStr)"))
                return
            }

            self.startJetsamMemoryWatchdog()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        memoryWatchdog?.cancel()
        memoryWatchdog = nil
        NinjacoreStopEngine()
        activeTunFd = -1
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let req = try? JSONDecoder().decode(TunnelIPCRequest.self, from: messageData) else {
            completionHandler?(nil)
            return
        }

        switch req.action {
        case "reload":
            if let newYAML = req.configYAML, !newYAML.isEmpty, activeTunFd > 0 {
                let errStr = NinjacoreReloadEngine(newYAML, activeTunFd)
                let resp = TunnelIPCResponse(
                    ok: errStr.isEmpty,
                    message: errStr.isEmpty ? "ok" : errStr,
                    memory: currentMemoryStats()
                )
                completionHandler?(try? JSONEncoder().encode(resp))
            } else {
                let resp = TunnelIPCResponse(ok: false, message: "missing YAML or inactive fd", memory: currentMemoryStats())
                completionHandler?(try? JSONEncoder().encode(resp))
            }

        case "gc":
            NinjacoreForceGC()
            let resp = TunnelIPCResponse(ok: true, message: "gc_done", memory: currentMemoryStats())
            completionHandler?(try? JSONEncoder().encode(resp))

        default: // "status"
            let resp = TunnelIPCResponse(ok: NinjacoreIsRunning(), message: "running", memory: currentMemoryStats())
            completionHandler?(try? JSONEncoder().encode(resp))
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        NinjacoreForceGC()
        completionHandler()
    }

    // MARK: - Network Settings Builder

    private func buildNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.19.0.2")
        settings.mtu = 1500

        // IPv4 virtual interface + LAN bypass routes so local controller (127.0.0.1:9090) & AirDrop never loop
        let ipv4 = NEIPv4Settings(addresses: ["198.19.0.1"], subnetMasks: ["255.255.255.252"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        ipv4.excludedRoutes = [
            NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
            NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
            NEIPv4Route(destinationAddress: "224.0.0.0", subnetMask: "240.0.0.0")
        ]
        settings.ipv4Settings = ipv4

        // Route all system DNS queries into Mihomo's 0.1ms Fake-IP DNS hijack (`any:53`)
        let dns = NEDNSSettings(servers: ["198.18.0.2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        // Hybrid HTTP/HTTPS system proxy settings pointing to local Mihomo Mixed Port (127.0.0.1:7890)
        // Preserves exact domain hostnames for Safari / URLSession apps with zero packet overhead
        let proxy = NEProxySettings()
        proxy.httpEnabled = true
        proxy.httpServer = NEProxyServer(address: "127.0.0.1", port: 7890)
        proxy.httpsEnabled = true
        proxy.httpsServer = NEProxyServer(address: "127.0.0.1", port: 7890)
        proxy.excludeSimpleHostnames = true
        proxy.exceptionList = [
            "127.0.0.0/8",
            "127.0.0.1",
            "::1",
            "localhost",
            "ip6-localhost",
            "ip6-loopback",
            "*.local",
            "10.0.0.0/8",
            "172.16.0.0/12",
            "192.168.0.0/16",
            "captive.apple.com"
        ]
        settings.proxySettings = proxy

        return settings
    }

    // MARK: - Config Resolution & Memory Guard

    private func resolveConfigYAML(options: [String: NSObject]?) -> String? {
        // 1. Immediate startVPNTunnel options
        if let direct = options?["configYAML"] as? String, !direct.isEmpty {
            return direct
        }
        // 2. Saved NETunnelProviderProtocol.providerConfiguration (works even without App Groups!)
        if let proto = protocolConfiguration as? NETunnelProviderProtocol,
           let saved = proto.providerConfiguration?["configYAML"] as? String,
           !saved.isEmpty {
            return saved
        }
        // 3. Shared App Group file fallback
        let fileURL = AppGroupHelper.workingDirectoryURL.appendingPathComponent("compiled_relay.yaml")
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }

    private func startJetsamMemoryWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler {
            // Trigger proactive Go GC whenever iOS extension memory headroom drops under 14 MB
            let availableBytes = CVNGetAvailableExtensionMemoryBytes()
            if availableBytes < 14 * 1024 * 1024 {
                NinjacoreForceGC()
            }
        }
        timer.resume()
        memoryWatchdog = timer
    }

    private func currentMemoryStats() -> GoMemoryStatsDTO? {
        let raw = NinjacoreGetMemoryStatsJSON()
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GoMemoryStatsDTO.self, from: data)
    }

    private func makeError(_ msg: String) -> NSError {
        NSError(domain: "com.clashvninja.ios.PacketTunnel", code: -1, userInfo: [
            NSLocalizedDescriptionKey: msg
        ])
    }
}
