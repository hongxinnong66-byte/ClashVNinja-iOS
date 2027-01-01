import Foundation

// MARK: - App Group & Dynamic Re-Sign Safe Helper
public enum AppGroupHelper {
    /// Dynamically resolves the App Group ID even if the user re-signs the IPA with a custom Bundle ID in Feather/ESign/Sideloadly.
    public static var resolvedGroupID: String {
        if let custom = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !custom.contains("$(") {
            return custom
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.clashvninja.ios"
        let baseID: String
        if bundleID.hasSuffix(".PacketTunnel") {
            baseID = String(bundleID.dropLast(".PacketTunnel".count))
        } else {
            baseID = bundleID
        }
        return "group.\(baseID)"
    }

    public static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedGroupID)
    }

    public static var workingDirectoryURL: URL {
        if let groupURL = sharedContainerURL {
            return groupURL.appendingPathComponent("MihomoWork", isDirectory: true)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("MihomoWork", isDirectory: true)
    }
}

// MARK: - Core Configuration Models

public enum ProxyRoutingMode: String, Codable, CaseIterable, Identifiable {
    case rule = "rule"
    case global = "global"
    case direct = "direct"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rule: return "规则"
        case .global: return "全局"
        case .direct: return "直连"
        }
    }

    public var subtitle: String {
        switch self {
        case .rule: return "国内应用直连，AI 与海外流量走静态住宅 SOCKS5 出口"
        case .global: return "使用 GLOBAL 策略组选择的出口，请在代理页确认节点"
        case .direct: return "全部流量走手机本地网络直连，不经过任何代理"
        }
    }
}

public enum EngineTunnelMode: String, Codable, CaseIterable, Identifiable {
    case packetTunnel = "tun"
    case localProxy = "local"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .packetTunnel: return "虚拟网卡模式 (TUN)"
        case .localProxy: return "本地代理模式 (免扩展)"
        }
    }

    public var hint: String {
        switch self {
        case .packetTunnel:
            return "需要独立安装，主应用与扩展须具备 Packet Tunnel 签名权限"
        case .localProxy:
            return "启动本机 127.0.0.1:7890 HTTP / 1080 SOCKS5（免费个人 Apple ID 自签可用）"
        }
    }
}

public struct Socks5EndpointModel: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var server: String
    public var port: Int
    public var username: String
    public var password: String
    public var tls: Bool
    public var skipCertVerify: Bool
    public var udp: Bool

    public init(
        id: UUID = UUID(),
        name: String = "静态住宅代理",
        server: String = "",
        port: Int = 443,
        username: String = "",
        password: String = "",
        tls: Bool = false,
        skipCertVerify: Bool = true,
        udp: Bool = false
    ) {
        self.id = id
        self.name = name
        self.server = server
        self.port = port
        self.username = username
        self.password = password
        self.tls = tls
        self.skipCertVerify = skipCertVerify
        self.udp = udp
    }

    /// Parses quick paste formats:
    /// 1. `ip:port:user:pass`
    /// 2. `user:pass@ip:port`
    /// 3. `socks5://user:pass@ip:port#Remark`
    public static func parseQuickString(_ raw: String, fallbackName: String = "静态住宅代理") -> Socks5EndpointModel? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if text.lowercased().hasPrefix("socks5://") || text.lowercased().hasPrefix("socks://"),
           let comps = URLComponents(string: text),
           let host = comps.host,
           let port = comps.port {
            let remark = comps.fragment?.removingPercentEncoding ?? fallbackName
            return Socks5EndpointModel(
                name: remark.isEmpty ? fallbackName : remark,
                server: host,
                port: port,
                username: comps.user?.removingPercentEncoding ?? "",
                password: comps.password?.removingPercentEncoding ?? ""
            )
        }

        if text.contains("@") {
            let parts = text.split(separator: "@", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let auth = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
                let addr = parts[1].split(separator: ":", maxSplits: 1).map(String.init)
                if addr.count == 2, let port = Int(addr[1]) {
                    return Socks5EndpointModel(
                        name: fallbackName,
                        server: addr[0],
                        port: port,
                        username: auth.first ?? "",
                        password: auth.count > 1 ? auth[1] : ""
                    )
                }
            }
        }

        let colons = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if colons.count >= 2, let port = Int(colons[1]) {
            let user = colons.count >= 3 ? colons[2] : ""
            let pass = colons.count >= 4 ? colons[3...].joined(separator: ":") : ""
            return Socks5EndpointModel(
                name: fallbackName,
                server: colons[0],
                port: port,
                username: user,
                password: pass
            )
        }
        return nil
    }
}

// MARK: - Go Compiler Bridge Payloads

public struct GoSocks5DTO: Codable {
    public let name: String
    public let server: String
    public let port: Int
    public let username: String
    public let password: String
    public let tls: Bool
    public let skipCertVerify: Bool
    public let udp: Bool
}

enum ProfileKind: String, CaseIterable, Identifiable, Codable {
    case builtIn = "默认规则", rules = "自定义规则", full = "完整配置"
    var id: String { rawValue }
    var code: String {
        switch self {
        case .builtIn: return "default"
        case .rules: return "rules"
        case .full: return "full"
        }
    }
}

public struct GoRelayBuildRequestDTO: Codable {
    let dnsOverride: String
    let logLevel: String
    let unified: Bool?
    let profile: String
    let source: String
    public let mode: String
    public let mixedPort: Int
    public let socksPort: Int
    public let controllerAddr: String
    public let controllerSecret: String
    public let subscriptionRaw: String
    public let staticEndpoints: [GoSocks5DTO]
    public let activeStaticName: String
    public let blockQuicUDP: Bool
    public let disableIPv6: Bool
    public let enableTCPFast: Bool
    public let enableAutoFastHop: Bool
    public let customDirectText: String
    public let customProxyText: String
}

public struct GoRelayBuildResponseDTO: Codable {
    let Rules: [String]?
    let Groups: [String]?
    public let ok: Bool
    public let error: String?
    public let validNodeNames: [String]?
    public let skippedNinjaNodes: [String]?
    public let totalParsed: Int?
    public let generatedConfigYAML: String?
}

public struct GoMemoryStatsDTO: Codable {
    public let allocMB: Double
    public let sysMB: Double
    public let numGoroutine: Int
    public let running: Bool
}

// MARK: - App <-> PacketTunnel IPC Messages

public struct TunnelIPCRequest: Codable {
    public let action: String // "status" | "reload" | "gc"
    public let configYAML: String?

    public init(action: String, configYAML: String? = nil) {
        self.action = action
        self.configYAML = configYAML
    }
}

public struct TunnelIPCResponse: Codable {
    public let ok: Bool
    public let message: String?
    public let memory: GoMemoryStatsDTO?

    public init(ok: Bool, message: String? = nil, memory: GoMemoryStatsDTO? = nil) {
        self.ok = ok
        self.message = message
        self.memory = memory
    }
}

// MARK: - Telemetry & Live UI Models

public struct TrafficPoint: Identifiable {
    public let id = UUID()
    public let timestamp: Date
    public let upBytesPerSec: Double
    public let downBytesPerSec: Double
}

public struct ExitIPCheckResult: Codable, Equatable {
    public let ip: String
    public let country: String?
    public let region: String?
    public let city: String?
    public let org: String?
}

public struct ActiveConnectionItem: Identifiable, Decodable {
    public let id: String
    public let upload: Int64
    public let download: Int64
    public let start: String
    public let chains: [String]
    public let rule: String
    public let metadata: Metadata

    public struct Metadata: Decodable {
        public let network: String
        public let type: String
        public let host: String
        public let destinationIP: String
        public let destinationPort: String
    }
}

public struct ConnectionsSnapshot: Decodable {
    public let downloadTotal: Int64
    public let uploadTotal: Int64
    public let connections: [ActiveConnectionItem]?
}
