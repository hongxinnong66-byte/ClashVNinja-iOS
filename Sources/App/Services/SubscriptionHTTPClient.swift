import Foundation

/// Handles airport subscription downloads, including:
/// 1. `User-Agent: clash-ninja/2.5.3` authentication to prevent HTTP 403 on Ninja 2.0 subscription endpoints
///    (with automatic fallback to `clash.meta/v1.19.36` for generic Clash airports);
/// 2. Raw-IP HTTPS subscription links (e.g., `https://45.x.x.x/...`) whose TLS certificate SAN is an airport domain.
public final class SubscriptionHTTPClient: NSObject, URLSessionDelegate {
    public static let shared = SubscriptionHTTPClient()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public func fetchSubscription(from url: URL) async throws -> String {
        let isLikelyNinja = url.absoluteString.lowercased().contains("ninja")
        let userAgents = isLikelyNinja
            ? ["clash-ninja/2.5.3", "clash-ninja/unknown", "clash.meta/v1.19.36"]
            : ["clash.meta/v1.19.36", "clash-ninja/2.5.3"]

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
                }
                if let text = String(data: data, encoding: .utf8),
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
            userInfo: [NSLocalizedDescriptionKey: "订阅内容为空或无法连接服务器"]
        )
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            // Allow bare-IP HTTPS subscription endpoints (e.g. https://45.x.x.x/...) used by Ninja airports
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
