import Foundation

extension Fetcher {
    private static let control = "https://www.apple.com/library/test/success.html"
    private static let slow = 4000

    private struct Reply {
        var status: Int?
        var milliseconds: Int

        var failed: Bool { (status ?? 500) >= 500 }
    }

    private static func ping(_ string: String) async -> Reply {
        let start = Date()
        guard let url = URL(string: string) else { return Reply(status: nil, milliseconds: 0) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let status: Int?
        do {
            let (_, response) = try await session.bytes(for: request)
            status = (response as? HTTPURLResponse)?.statusCode
        } catch {
            status = nil
        }
        return Reply(status: status, milliseconds: Int(Date().timeIntervalSince(start) * 1000))
    }

    static func probe(_ endpoints: [Endpoint]) async throws -> Report {
        guard await !ping(control).failed else { throw FetchError.badResponse }
        let replies = await withTaskGroup(of: (Int, Reply).self) { group in
            for (index, endpoint) in endpoints.enumerated() {
                group.addTask { (index, await ping(endpoint.url)) }
            }
            var replies = [Reply](repeating: Reply(status: nil, milliseconds: 0), count: endpoints.count)
            for await (index, reply) in group { replies[index] = reply }
            return replies
        }
        let components = zip(endpoints, replies).map { endpoint, reply in
            let level: StatusLevel = reply.failed ? .major : reply.milliseconds > slow ? .minor : .operational
            let detail = reply.status.map { String(localized: "HTTP \($0) in \(reply.milliseconds) ms") } ?? String(localized: "No response")
            return Component(id: endpoint.url, name: String(localized: String.LocalizationValue(endpoint.name)), group: detail, level: level)
        }
        let failed = components.filter { $0.level == .major }
        let level: StatusLevel
        if failed.count == components.count {
            level = .critical
        } else if replies.first?.failed == true {
            level = .major
        } else if !failed.isEmpty || components.contains(where: { $0.level == .minor }) {
            level = .minor
        } else {
            level = .operational
        }
        guard level > .operational else {
            return Report(level: .operational, summary: String(localized: "Reachable"), components: components)
        }
        let host = URL(string: endpoints.first?.url ?? "")?.host() ?? String(localized: "Service")
        let title = failed.isEmpty
            ? String(localized: "Slow responses from \(host)")
            : String(localized: "\(failed.map(\.name).joined(separator: ", ")) not responding")
        let incident = Incident(
            id: "probe",
            title: title,
            stage: String(localized: "Probed just now"),
            detail: String(localized: "Checked from this device. Other sites respond normally, so this is unlikely to be your connection."),
            url: nil,
            level: level
        )
        return Report(level: level, summary: title, incidents: [incident], components: components)
    }
}
