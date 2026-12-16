import Foundation

extension Fetcher {
    static func google(_ base: String) async throws -> Report {
        struct Entry: Decodable {
            struct Update: Decodable {
                var text: String?
                var when: String?
            }
            var id: String
            var begin: String?
            var end: String?
            var external_desc: String?
            var most_recent_update: Update?
            var status_impact: String?
            var severity: String?
            var service_name: String?
            var uri: String?
        }
        func clean(_ text: String?) -> String? {
            guard let text else { return nil }
            let lines = text.replacing("**", with: "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let useful = lines.filter { !$0.isEmpty && !["Title", "Summary", "Description"].contains($0) }
            return useful.isEmpty ? nil : useful.joined(separator: "\n")
        }
        func toIncident(_ entry: Entry, resolved: Bool) -> Incident {
            let high = entry.severity == "high"
            let level: StatusLevel = switch entry.status_impact {
            case "SERVICE_OUTAGE": high ? .critical : .major
            case "SERVICE_DISRUPTION": high ? .major : .minor
            default: .minor
            }
            let description = clean(entry.external_desc)
            let endDate = Parse.date(entry.end)
            let updatedDate = Parse.date(entry.most_recent_update?.when) ?? endDate
            return Incident(
                id: entry.id,
                title: description?.split(separator: "\n").first.map(String.init) ?? entry.service_name ?? String(localized: "Incident"),
                stage: resolved ? String(localized: "Resolved") : Parse.stage(entry.status_impact?.replacing("SERVICE_", with: "")),
                detail: clean(entry.most_recent_update?.text).map { String($0.prefix(600)) },
                startedAt: Parse.date(entry.begin),
                updatedAt: updatedDate,
                resolvedAt: endDate,
                url: entry.uri.flatMap { URL(string: "\(base)/\($0)") },
                level: level,
                isResolved: resolved
            )
        }
        let entries = try await json([Entry].self, "\(base)/incidents.json")
        let incidents = entries.filter { $0.end == nil }.map { toIncident($0, resolved: false) }
        let pastIncidents = entries
            .filter { $0.end != nil }
            .sorted { (Parse.date($0.end) ?? .distantPast) > (Parse.date($1.end) ?? .distantPast) }
            .prefix(20)
            .map { toIncident($0, resolved: true) }
        return .from(incidents: incidents, pastIncidents: pastIncidents)
    }

    static func aws() async throws -> Report {
        struct Event: Decodable {
            struct Log: Decodable {
                var summary: String?
                var message: String?
            }
            var date: String?
            var arn: String?
            var region_name: String?
            var status: String?
            var service_name: String?
            var summary: String?
            var event_log: [Log]?
        }
        let raw = try await data("https://health.aws.amazon.com/public/currentevents")
        guard let string = String(data: raw, encoding: .utf16) ?? String(data: raw, encoding: .utf8) else {
            throw FetchError.unreadable
        }
        let events = try JSONDecoder().decode([Event].self, from: Data(string.utf8))
        let incidents = events.enumerated().map { index, event in
            let place = [event.service_name, event.region_name].compactMap { $0 }.joined(separator: ", ")
            return Incident(
                id: event.arn ?? "event-\(index)",
                title: [place, event.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": "),
                stage: event.event_log?.last?.summary,
                detail: Parse.plain(event.event_log?.last?.message).map { String($0.prefix(600)) },
                updatedAt: event.date.flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
                url: URL(string: "https://health.aws.amazon.com/health/status"),
                level: event.status == "3" ? .major : .minor
            )
        }
        return .from(incidents: incidents)
    }

    static func apple(developer: Bool) async throws -> Report {
        struct Payload: Decodable {
            struct Event: Decodable {
                var messageId: String?
                var statusType: String?
                var message: String?
                var eventStatus: String?
                var epochStartDate: Double?
                var epochEndDate: Double?
                var usersAffected: String?
            }
            struct Item: Decodable {
                var serviceName: String
                var events: [Event]?
            }
            var services: [Item]
        }
        let path = developer ? "developer/system_status_en_US.js" : "system_status_en_US.js"
        let raw = String(decoding: try await data("https://www.apple.com/support/systemstatus/data/\(path)"), as: UTF8.self)
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}") else { throw FetchError.unreadable }
        let payload = try JSONDecoder().decode(Payload.self, from: Data(raw[start...end].utf8))
        var incidents: [Incident] = []
        var pastIncidents: [Incident] = []
        var components: [Component] = []
        for item in payload.services {
            var worst = StatusLevel.operational
            for event in item.events ?? [] {
                let ongoing = event.eventStatus == "ongoing"
                let resolved = event.eventStatus == "resolved"
                guard ongoing || resolved else { continue }
                let level: StatusLevel = switch event.statusType {
                case "Outage": .major
                case "Maintenance": .maintenance
                default: .minor
                }
                let started = event.epochStartDate.map { Date(timeIntervalSince1970: $0 / 1000) }
                let ended = event.epochEndDate.map { Date(timeIntervalSince1970: $0 / 1000) }
                let incident = Incident(
                    id: "\(item.serviceName)-\(event.messageId ?? "")",
                    title: "\(item.serviceName): \(event.statusType ?? String(localized: "Issue"))",
                    stage: resolved ? String(localized: "Resolved") : event.usersAffected,
                    detail: event.message,
                    startedAt: started,
                    updatedAt: ended ?? started,
                    resolvedAt: resolved ? (ended ?? started) : nil,
                    url: nil,
                    level: level,
                    isResolved: resolved
                )
                if ongoing {
                    worst = max(worst, level)
                    incidents.append(incident)
                } else {
                    pastIncidents.append(incident)
                }
            }
            components.append(Component(id: item.serviceName, name: item.serviceName, group: nil, level: worst))
        }
        return .from(incidents: incidents, pastIncidents: pastIncidents, components: components)
    }

    static func slack() async throws -> Report {
        struct Current: Decodable {
            struct Note: Decodable {
                var body: String?
            }
            struct Event: Decodable {
                var id: Int?
                var title: String?
                var type: String?
                var status: String?
                var url: String?
                var date_updated: String?
                var notes: [Note]?
            }
            var active_incidents: [Event]?
        }
        let current = try await json(Current.self, "https://slack-status.com/api/v2.0.0/current")
        let incidents = (current.active_incidents ?? []).enumerated().map { index, event in
            let level: StatusLevel = switch event.type {
            case "outage": .major
            case "maintenance": .maintenance
            case "notice": .operational
            default: .minor
            }
            return Incident(
                id: event.id.map(String.init) ?? "event-\(index)",
                title: event.title ?? String(localized: "Incident"),
                stage: Parse.stage(event.type),
                detail: Parse.plain(event.notes?.first?.body).map { String($0.prefix(600)) },
                updatedAt: Parse.date(event.date_updated),
                url: event.url.flatMap(URL.init(string:)),
                level: level
            )
        }
        return .from(incidents: incidents)
    }

    static func meta(only ids: [String]? = nil) async throws -> Report {
        struct Org: Decodable {
            struct Item: Decodable {
                var name: String
                var status: String?
            }
            var id: String
            var name: String
            var services: [Item]
        }
        func level(_ status: String?) -> StatusLevel {
            let status = status?.lowercased() ?? ""
            if status.contains("high") { return .major }
            if status.contains("disruption") { return .minor }
            return .operational
        }
        let orgs = try await json([Org].self, "https://metastatus.com/data/orgs.json")
            .filter { ids?.contains($0.id) ?? true }
        var incidents: [Incident] = []
        let components = orgs.map { org in
            for item in org.services where level(item.status) > .operational {
                incidents.append(Incident(
                    id: "\(org.id)-\(item.name)",
                    title: "\(org.name): \(item.name)",
                    stage: item.status,
                    url: URL(string: "https://metastatus.com/\(org.id)"),
                    level: level(item.status)
                ))
            }
            return Component(id: org.id, name: org.name, group: nil, level: org.services.map { level($0.status) }.max() ?? .operational)
        }
        return .from(incidents: incidents, components: components)
    }

    static func microsoft365() async throws -> Report {
        struct Post: Decodable {
            var ServiceDisplayName: String
            var Status: String?
            var Title: String?
            var Message: String?
            var LastUpdatedTime: String?
        }
        func level(_ status: String?) -> StatusLevel {
            let status = status?.lowercased() ?? "operational"
            if status.contains("operational") || status.contains("restored") { return .operational }
            if status.contains("interruption") || status.contains("outage") { return .major }
            return .minor
        }
        let posts = try await json([Post].self, "https://status.cloud.microsoft/api/posts/m365Consumer")
        var incidents: [Incident] = []
        let components = posts.map { post in
            let current = level(post.Status)
            if current > .operational {
                let title = post.Title ?? ""
                incidents.append(Incident(
                    id: post.ServiceDisplayName,
                    title: title.isEmpty ? post.ServiceDisplayName : "\(post.ServiceDisplayName): \(title)",
                    stage: post.Status,
                    detail: Parse.plain(post.Message),
                    updatedAt: Parse.date(post.LastUpdatedTime),
                    url: nil,
                    level: current
                ))
            }
            return Component(id: post.ServiceDisplayName, name: post.ServiceDisplayName, group: nil, level: current)
        }
        return .from(incidents: incidents, components: components)
    }

    static func playstation() async throws -> Report {
        struct Region: Decodable {
            struct Entry: Decodable {
                var statusType: String?
            }
            struct Item: Decodable {
                var serviceName: String
                var status: [Entry]?
            }
            struct Country: Decodable {
                var services: [Item]?
            }
            var status: [Entry]?
            var countries: [Country]?
        }
        func level(_ entries: [Region.Entry]?) -> StatusLevel {
            guard let entries, !entries.isEmpty else { return .operational }
            return entries.contains { ($0.statusType ?? "").lowercased().contains("outage") } ? .major : .minor
        }
        let region = try await json(Region.self, "https://status.playstation.com/data/statuses/region/SCEA.json")
        let components = (region.countries?.first?.services ?? []).map {
            Component(id: $0.serviceName, name: $0.serviceName, group: nil, level: level($0.status))
        }
        return .from(incidents: [], components: components, floor: level(region.status))
    }

    static func nintendo() async throws -> Report {
        struct Status: Decodable {
            struct Entry: Decodable {
                var message: String?
                var software_title: String?
                var begin: String?
            }
            var operational_statuses: [Entry]?
        }
        let status = try await json(Status.self, "https://www.nintendo.co.jp/netinfo/en_US/status.json")
        let incidents = (status.operational_statuses ?? []).enumerated().map { index, entry in
            Incident(
                id: "status-\(index)",
                title: entry.software_title.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Network service issue"),
                stage: entry.begin,
                detail: Parse.plain(entry.message),
                url: nil,
                level: .minor
            )
        }
        return .from(incidents: incidents)
    }

    static func heroku() async throws -> Report {
        struct Current: Decodable {
            struct System: Decodable {
                var system: String
                var status: String
            }
            struct Update: Decodable {
                var contents: String?
            }
            struct Event: Decodable {
                var id: Int?
                var title: String?
                var state: String?
                var full_url: String?
                var updated_at: String?
                var updates: [Update]?
            }
            var status: [System]
            var incidents: [Event]?
        }
        func level(_ color: String) -> StatusLevel {
            switch color {
            case "green": .operational
            case "blue": .maintenance
            case "red": .major
            default: .minor
            }
        }
        let current = try await json(Current.self, "https://status.heroku.com/api/v4/current-status")
        let components = current.status.map { Component(id: $0.system, name: $0.system, group: nil, level: level($0.status)) }
        let incidents = (current.incidents ?? []).enumerated().map { index, event in
            Incident(
                id: event.id.map(String.init) ?? "incident-\(index)",
                title: event.title ?? String(localized: "Incident"),
                stage: Parse.stage(event.state),
                detail: Parse.plain(event.updates?.first?.contents),
                updatedAt: Parse.date(event.updated_at),
                url: event.full_url.flatMap(URL.init(string:)),
                level: .minor
            )
        }
        return .from(incidents: incidents, components: components)
    }

    static func zendesk() async throws -> Report {
        struct Active: Decodable {
            struct Attributes: Decodable {
                var title: String?
                var impact: String?
                var started_at: String?
                var status: String?
            }
            struct Entry: Decodable {
                var id: String
                var attributes: Attributes
            }
            var data: [Entry]
        }
        let active = try await json(Active.self, "https://status.zendesk.com/api/incidents/active")
        let incidents = active.data.map { entry in
            let level: StatusLevel = switch entry.attributes.impact {
            case "critical": .critical
            case "major": .major
            default: .minor
            }
            return Incident(
                id: entry.id,
                title: entry.attributes.title ?? String(localized: "Incident"),
                stage: Parse.stage(entry.attributes.status),
                updatedAt: Parse.date(entry.attributes.started_at),
                url: URL(string: "https://status.zendesk.com"),
                level: level
            )
        }
        return .from(incidents: incidents)
    }

    static func azureDevOps() async throws -> Report {
        struct Health: Decodable {
            struct Status: Decodable {
                var health: String
                var message: String?
            }
            struct Geography: Decodable {
                var name: String
                var health: String
            }
            struct Item: Decodable {
                var id: String
                var geographies: [Geography]
            }
            var status: Status
            var services: [Item]
        }
        func level(_ health: String) -> StatusLevel {
            switch health {
            case "healthy": .operational
            case "advisory": .maintenance
            case "degraded": .minor
            default: .major
            }
        }
        let health = try await json(Health.self, "https://status.dev.azure.com/_apis/status/health")
        let components = health.services.map { item in
            Component(id: item.id, name: item.id, group: nil, level: item.geographies.map { level($0.health) }.max() ?? .operational)
        }
        let overall = level(health.status.health)
        var incidents: [Incident] = []
        if overall > .operational {
            let affected = health.services.flatMap { item in
                item.geographies.filter { $0.health != "healthy" }.map { "\(item.id) (\($0.name))" }
            }
            incidents.append(Incident(
                id: "azure-devops",
                title: health.status.message ?? overall.phrase,
                stage: Parse.stage(health.status.health),
                detail: affected.isEmpty ? nil : affected.joined(separator: ", "),
                url: URL(string: "https://status.dev.azure.com"),
                level: overall
            ))
        }
        return .from(incidents: incidents, components: components, floor: overall)
    }
}
