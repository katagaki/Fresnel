import Foundation

extension Fetcher {
    private struct StatuspageSummary: Decodable {
        struct Status: Decodable {
            var indicator: String
            var description: String?
        }
        struct Item: Decodable {
            var id: String?
            var name: String?
            var status: String?
            var group_id: String?
            var group: Bool?
        }
        struct Update: Decodable {
            var body: String?
        }
        struct Event: Decodable {
            var id: String?
            var name: String?
            var status: String?
            var impact: String?
            var shortlink: String?
            var created_at: String?
            var started_at: String?
            var updated_at: String?
            var resolved_at: String?
            var incident_updates: [Update]?
        }
        struct IncidentFeed: Decodable {
            var incidents: [Event]?
        }
        var status: Status
        var components: [Item]?
        var incidents: [Event]?
        var scheduled_maintenances: [Event]?
    }

    private static func level(indicator: String?) -> StatusLevel {
        switch indicator {
        case "none", "operational": .operational
        case "maintenance", "under_maintenance": .maintenance
        case "major", "partial_outage": .major
        case "critical", "major_outage", "full_outage": .critical
        default: .minor
        }
    }

    static func statuspage(_ host: String) async throws -> Report {
        async let summaryTask = json(StatuspageSummary.self, "https://\(host)/api/v2/summary.json")
        async let historyTask: StatuspageSummary.IncidentFeed? = try? json(StatuspageSummary.IncidentFeed.self, "https://\(host)/api/v2/incidents.json")
        let summary = try await summaryTask
        let history = await historyTask
        let items = summary.components ?? []
        let groups = Dictionary(items.filter { $0.group == true }.compactMap { item in
            item.id.map { ($0, item.name ?? "") }
        }, uniquingKeysWith: { first, _ in first })
        let components = items.filter { $0.group != true }.enumerated().map { index, item in
            Component(
                id: item.id ?? "\(index)",
                name: item.name ?? String(localized: "Component"),
                group: item.group_id.flatMap { groups[$0] },
                level: level(indicator: item.status)
            )
        }
        var incidents = (summary.incidents ?? []).enumerated().map { index, event in
            Incident(
                id: event.id ?? "incident-\(index)",
                title: event.name ?? String(localized: "Incident"),
                stage: Parse.stage(event.status),
                detail: Parse.plain(event.incident_updates?.first?.body),
                startedAt: Parse.date(event.started_at ?? event.created_at),
                updatedAt: Parse.date(event.updated_at),
                resolvedAt: Parse.date(event.resolved_at),
                url: event.shortlink.flatMap(URL.init(string:)),
                level: level(indicator: event.impact),
                isResolved: false
            )
        }
        let active = (summary.scheduled_maintenances ?? []).filter { ["in_progress", "verifying"].contains($0.status ?? "") }
        incidents += active.enumerated().map { index, event in
            Incident(
                id: event.id ?? "maintenance-\(index)",
                title: event.name ?? String(localized: "Maintenance"),
                stage: Parse.stage(event.status),
                detail: Parse.plain(event.incident_updates?.first?.body),
                startedAt: Parse.date(event.started_at ?? event.created_at),
                updatedAt: Parse.date(event.updated_at),
                resolvedAt: Parse.date(event.resolved_at),
                url: event.shortlink.flatMap(URL.init(string:)),
                level: .maintenance,
                isResolved: false
            )
        }
        let activeIDs = Set(incidents.map(\.id))
        let resolvedStatuses: Set<String> = ["resolved", "completed", "postmortem"]
        let pastIncidents: [Incident] = (history?.incidents ?? [])
            .filter { event in
                if let id = event.id, activeIDs.contains(id) { return false }
                let status = (event.status ?? "").lowercased()
                return resolvedStatuses.contains(status) || event.resolved_at != nil
            }
            .prefix(20)
            .enumerated()
            .map { index, event in
                Incident(
                    id: event.id ?? "past-\(index)",
                    title: event.name ?? String(localized: "Incident"),
                    stage: Parse.stage(event.status),
                    detail: Parse.plain(event.incident_updates?.first?.body),
                    startedAt: Parse.date(event.started_at ?? event.created_at),
                    updatedAt: Parse.date(event.updated_at ?? event.resolved_at),
                    resolvedAt: Parse.date(event.resolved_at),
                    url: event.shortlink.flatMap(URL.init(string:)),
                    level: level(indicator: event.impact),
                    isResolved: true
                )
            }
        let overall = level(indicator: summary.status.indicator)
        let text = incidents.max(by: { $0.level < $1.level })?.title ?? summary.status.description ?? overall.phrase
        return Report(level: overall, summary: text, incidents: incidents, pastIncidents: pastIncidents, components: components)
    }

    static func statuspageBasic(_ host: String) async throws -> Report {
        struct Basic: Decodable {
            var status: StatuspageSummary.Status
        }
        let basic = try await json(Basic.self, "https://\(host)/api/v2/status.json")
        let overall = level(indicator: basic.status.indicator)
        return Report(level: overall, summary: basic.status.description ?? overall.phrase)
    }

    static func instatus(_ host: String) async throws -> Report {
        struct Summary: Decodable {
            struct Page: Decodable {
                var status: String
            }
            struct Event: Decodable {
                var id: String?
                var name: String?
                var status: String?
                var impact: String?
                var url: String?
                var started: String?
                var start: String?
            }
            var page: Page
            var activeIncidents: [Event]?
            var activeMaintenances: [Event]?
        }
        func impact(_ raw: String?) -> StatusLevel {
            switch raw {
            case "MAJOROUTAGE": .critical
            case "PARTIALOUTAGE": .major
            case "UNDERMAINTENANCE": .maintenance
            default: .minor
            }
        }
        let summary = try await json(Summary.self, "https://\(host)/summary.json")
        var incidents = (summary.activeIncidents ?? []).enumerated().map { index, event in
            Incident(
                id: event.id ?? "incident-\(index)",
                title: event.name ?? String(localized: "Incident"),
                stage: Parse.stage(event.status),
                updatedAt: Parse.date(event.started),
                url: event.url.flatMap(URL.init(string:)),
                level: impact(event.impact)
            )
        }
        let running = (summary.activeMaintenances ?? []).filter { $0.status == "INPROGRESS" }
        incidents += running.enumerated().map { index, event in
            Incident(
                id: event.id ?? "maintenance-\(index)",
                title: event.name ?? String(localized: "Maintenance"),
                stage: String(localized: "In progress"),
                updatedAt: Parse.date(event.start),
                url: event.url.flatMap(URL.init(string:)),
                level: .maintenance
            )
        }
        let floor: StatusLevel = switch summary.page.status {
        case "UP": .operational
        case "UNDERMAINTENANCE": .maintenance
        default: .minor
        }
        if floor == .operational {
            return Report(level: .operational, summary: String(localized: "All systems operational"), incidents: incidents.filter { $0.level == .maintenance })
        }
        return .from(incidents: incidents, floor: floor)
    }

    static func betterstack(_ host: String) async throws -> Report {
        struct Index: Decodable {
            struct Attributes: Decodable {
                var aggregate_state: String?
                var public_name: String?
                var status: String?
                var title: String?
                var ends_at: String?
                var starts_at: String?
                var report_type: String?
            }
            struct Resource: Decodable {
                var id: String?
                var type: String?
                var attributes: Attributes?
            }
            var data: Resource
            var included: [Resource]?
        }
        func state(_ raw: String?) -> StatusLevel {
            switch raw {
            case "operational", "resolved", "not_monitored", nil: .operational
            case "maintenance": .maintenance
            case "downtime": .critical
            default: .minor
            }
        }
        let index = try await json(Index.self, "https://\(host)/index.json")
        let included = index.included ?? []
        let components = included.filter { $0.type == "status_page_resource" }.enumerated().map { position, resource in
            Component(
                id: resource.id ?? "\(position)",
                name: resource.attributes?.public_name ?? String(localized: "Component"),
                group: nil,
                level: state(resource.attributes?.status)
            )
        }
        let now = Date()
        var incidents: [Incident] = []
        var pastIncidents: [Incident] = []
        for (position, resource) in included.filter({ $0.type == "status_report" }).enumerated() {
            guard let attributes = resource.attributes else { continue }
            let level = state(attributes.aggregate_state)
            let started = Parse.date(attributes.starts_at)
            let ended = Parse.date(attributes.ends_at)
            let isActive = level > .operational && (started ?? now) <= now && (ended ?? .distantFuture) > now
            let isPast = (ended != nil && ended! <= now) || (attributes.aggregate_state == "resolved")
            guard isActive || isPast else { continue }
            let item = Incident(
                id: resource.id ?? "report-\(position)",
                title: attributes.title ?? String(localized: "Incident"),
                stage: attributes.report_type == "maintenance" ? String(localized: "Maintenance") : Parse.stage(attributes.aggregate_state),
                startedAt: started,
                updatedAt: ended ?? started,
                resolvedAt: isPast ? (ended ?? started) : nil,
                url: resource.id.flatMap { URL(string: "https://\(host)/incident/\($0)") },
                level: attributes.report_type == "maintenance" ? .maintenance : (level == .operational ? .minor : level),
                isResolved: !isActive
            )
            if isActive {
                incidents.append(item)
            } else if pastIncidents.count < 20 {
                pastIncidents.append(item)
            }
        }
        let overall = state(index.data.attributes?.aggregate_state)
        let text = overall == .operational ? String(localized: "All systems operational") : incidents.first?.title ?? overall.phrase
        return Report(level: overall, summary: text, incidents: incidents, pastIncidents: pastIncidents, components: components)
    }
}
