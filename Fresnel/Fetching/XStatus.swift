import Foundation

extension Fetcher {
    static func xDeveloper() async throws -> Report {
        struct Number: Decodable {
            var value: Double

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let number = try? container.decode(Double.self) {
                    value = number
                } else {
                    value = Double(try container.decode(String.self)) ?? 0
                }
            }
        }
        struct Route: Decodable {
            var route: String
            var status: String
            var success_rate: Number?
            var total_requests: Number?
        }
        struct Center: Decodable {
            var overall: String
        }
        struct Status: Decodable {
            var overall: String
            var last_updated: Number?
            var atla: Center?
            var pdxa: Center?
            var endpoints: [Route]
        }
        func level(_ status: String) -> StatusLevel {
            switch status {
            case "degraded": .minor
            case "outage": .major
            default: .operational
            }
        }
        let status = try await json(Status.self, "https://developer.x.com/api/status")
        let updated = status.last_updated.map { Date(timeIntervalSince1970: $0.value) }
        var components = [(String(localized: "Atlanta data center"), status.atla), (String(localized: "Portland data center"), status.pdxa)].compactMap { name, center in
            center.map { Component(id: name, name: name, group: nil, level: level($0.overall)) }
        }
        let affected = status.endpoints
            .filter { level($0.status) > .operational }
            .sorted { ($0.success_rate?.value ?? 1) < ($1.success_rate?.value ?? 1) }
        components += affected.map { route in
            let rate = (route.success_rate?.value ?? 1).formatted(.percent.precision(.fractionLength(0)))
            let requests = Int(route.total_requests?.value ?? 0)
            return Component(id: route.route, name: route.route, group: String(localized: "\(rate) success, \(requests) requests"), level: level(route.status))
        }
        let overall = level(status.overall)
        guard overall > .operational else {
            return Report(level: .operational, summary: String(localized: "All systems operational"), components: components)
        }
        let title = overall == .minor ? String(localized: "Degraded performance on some endpoints") : String(localized: "X is actively investigating an outage")
        let incident = Incident(
            id: "x-overall",
            title: title,
            stage: Parse.stage(status.overall),
            detail: affected.isEmpty ? nil : String(localized: "Affected: \(affected.prefix(8).map(\.route).joined(separator: ", "))"),
            updatedAt: updated,
            url: URL(string: "https://developer.x.com/status"),
            level: overall
        )
        return Report(level: overall, summary: title, incidents: [incident], components: components)
    }
}
