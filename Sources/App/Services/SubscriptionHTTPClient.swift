import Foundation
import NinjaCore

public final class SubscriptionHTTPClient {
    public static let shared = SubscriptionHTTPClient()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    public func fetchSubscription(from url: URL) async throws -> String {
        let userAgents = ["clash-ninja/2.5.3", "clash.meta/v1.19.36"]

        var lastStatusCode: Int = 0
        var lastError: Error?

        for ua in userAgents {
            do {
                var request = URLRequest(url: url)
                request.setValue(ua, forHTTPHeaderField: "User-Agent")
                request.setValue("*/*", forHTTPHeaderField: "Accept")

                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse {
                    lastStatusCode = http.statusCode
                    if !(200...299).contains(http.statusCode) {
                        continue
                    }
                    lastStatusCode = 0
                }
                if let text = String(data: data, encoding: .utf8),
                   NinjacoreIsSubscriptionConfig(text) {
                    return text
                }
            } catch {
                lastError = error
            }
        }

        if lastStatusCode != 0 {
            throw NSError(
                domain: "SubscriptionHTTPClient",
                code: lastStatusCode,
                userInfo: [NSLocalizedDescriptionKey: "订阅服务器返回 HTTP \(lastStatusCode)"]
            )
        }
        throw lastError ?? NSError(
            domain: "SubscriptionHTTPClient",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "订阅响应不含可用配置"]
        )
    }

}
