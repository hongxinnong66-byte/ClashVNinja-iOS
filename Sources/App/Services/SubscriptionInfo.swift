import Foundation

enum SubscriptionInfo {
    static func summary(_ response: HTTPURLResponse?) -> String? {
        guard let line = response?.value(forHTTPHeaderField: "Subscription-Userinfo") else { return nil }
        var fields = [String:Int64]()
        for pair in line.components(separatedBy: ";") {
            let parts = pair.components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let value = Int64(parts[1]), value >= 0 { fields[parts[0].lowercased()] = value }
        }
        var result: [String] = []
        let used = (fields["upload"] ?? 0).addingReportingOverflow(fields["download"] ?? 0)
        if let total = fields["total"], total > 0 && !used.overflow {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .binary
            result.append(formatter.string(fromByteCount: used.partialValue) + " / " + formatter.string(fromByteCount: total))
        }
        if let end = fields["expire"], end > 0 && end < 253402300800 {
            let date = Date(timeIntervalSince1970: Double(end))
            result.append(date.formatted(date: .numeric, time: .omitted) + " 到期")
        }
        return result.isEmpty ? nil : result.joined(separator: " · ")
    }

    static func fetch(_ item: LocalProfile) async throws -> LocalProfile {
        guard let url = URL(string: item.remote.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https" else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("clash.meta/v1.19.27", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 4194305), data.count <= 4194304, let yaml = String(data: data, encoding: .utf8), !yaml.isEmpty else { throw URLError(.cannotDecodeContentData) }
        var next = item
        next.yaml = yaml
        next.usage = summary(http)
        next.updated = Date()
        return next
    }
}
