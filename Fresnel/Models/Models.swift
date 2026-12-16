import Foundation

enum StatusLevel: Int, Codable, Comparable, Sendable {
    case operational, maintenance, minor, major, critical

    static func < (lhs: StatusLevel, rhs: StatusLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var phrase: String {
        switch self {
        case .operational: String(localized: "Operational")
        case .maintenance: String(localized: "Under maintenance")
        case .minor: String(localized: "Degraded")
        case .major: String(localized: "Partial outage")
        case .critical: String(localized: "Major outage")
        }
    }
}

struct Incident: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var title: String
    var stage: String?
    var detail: String?
    var startedAt: Date?
    var updatedAt: Date?
    var resolvedAt: Date?
    var url: URL?
    var level: StatusLevel
    var isResolved: Bool

    init(
        id: String,
        title: String,
        stage: String? = nil,
        detail: String? = nil,
        startedAt: Date? = nil,
        updatedAt: Date? = nil,
        resolvedAt: Date? = nil,
        url: URL? = nil,
        level: StatusLevel,
        isResolved: Bool = false
    ) {
        self.id = id
        self.title = title
        self.stage = stage
        self.detail = detail
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
        self.url = url
        self.level = level
        self.isResolved = isResolved
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        stage = try container.decodeIfPresent(String.self, forKey: .stage)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        resolvedAt = try container.decodeIfPresent(Date.self, forKey: .resolvedAt)
        url = try container.decodeIfPresent(URL.self, forKey: .url)
        level = try container.decode(StatusLevel.self, forKey: .level)
        isResolved = try container.decodeIfPresent(Bool.self, forKey: .isResolved) ?? false
    }
}

struct Component: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var group: String?
    var level: StatusLevel
}

struct Report: Codable, Sendable {
    var level: StatusLevel
    var summary: String
    var incidents: [Incident] = []
    var pastIncidents: [Incident] = []
    var components: [Component] = []
    var fetchedAt = Date()

    init(
        level: StatusLevel,
        summary: String,
        incidents: [Incident] = [],
        pastIncidents: [Incident] = [],
        components: [Component] = [],
        fetchedAt: Date = Date()
    ) {
        self.level = level
        self.summary = summary
        self.incidents = incidents
        self.pastIncidents = pastIncidents
        self.components = components
        self.fetchedAt = fetchedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try container.decode(StatusLevel.self, forKey: .level)
        summary = try container.decode(String.self, forKey: .summary)
        incidents = try container.decodeIfPresent([Incident].self, forKey: .incidents) ?? []
        pastIncidents = try container.decodeIfPresent([Incident].self, forKey: .pastIncidents) ?? []
        components = try container.decodeIfPresent([Component].self, forKey: .components) ?? []
        fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt) ?? Date()
    }
}

enum ServiceState: Equatable {
    case checking
    case unavailable
    case known(StatusLevel)
}

enum Category: String, CaseIterable, Identifiable, Sendable {
    case platforms, cloud, hosting, developer, ai, work, social, payments, media, lifestyle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .platforms: String(localized: "Platforms")
        case .cloud: String(localized: "Cloud & Network")
        case .hosting: String(localized: "Hosting & Data")
        case .developer: String(localized: "Developer Tools")
        case .ai: String(localized: "AI")
        case .work: String(localized: "Work & Productivity")
        case .social: String(localized: "Social & Messaging")
        case .payments: String(localized: "Payments & Commerce")
        case .media: String(localized: "Games & Media")
        case .lifestyle: String(localized: "Home, Health & Learning")
        }
    }

    var symbol: String {
        switch self {
        case .platforms: "square.grid.2x2"
        case .cloud: "cloud"
        case .hosting: "server.rack"
        case .developer: "hammer"
        case .ai: "sparkle"
        case .work: "briefcase"
        case .social: "bubble.left.and.bubble.right"
        case .payments: "creditcard"
        case .media: "gamecontroller"
        case .lifestyle: "house"
        }
    }
}

enum Source: Hashable, Sendable {
    case statuspage(String)
    case statuspageBasic(String)
    case instatus(String)
    case betterstack(String)
    case feed(String)
    case google(String)
    case aws
    case apple(developer: Bool)
    case slack
    case meta
    case metaOrgs([String])
    case azureDevOps
    case probe([Endpoint])
    case xDeveloper
    case microsoft365
    case playstation
    case nintendo
    case heroku
    case zendesk

    var label: String {
        switch self {
        case .statuspage, .statuspageBasic: String(localized: "Statuspage API")
        case .instatus: String(localized: "Instatus API")
        case .betterstack: String(localized: "Better Stack API")
        case .feed: String(localized: "RSS feed (inferred)")
        case .metaOrgs: String(localized: "Meta business platform status")
        case .probe: String(localized: "Reachability probe from this device")
        case .xDeveloper: String(localized: "X Developer Platform live monitoring")
        default: String(localized: "Provider status API")
        }
    }

    var page: URL {
        let string: String
        switch self {
        case .statuspage(let host), .statuspageBasic(let host), .instatus(let host), .betterstack(let host):
            string = "https://\(host)"
        case .feed(let feed):
            let url = URL(string: feed)
            string = "https://\(url?.host() ?? "")"
        case .google(let base): string = base
        case .aws: string = "https://health.aws.amazon.com/health/status"
        case .apple(let developer):
            string = developer ? "https://developer.apple.com/system-status/" : "https://www.apple.com/support/systemstatus/"
        case .slack: string = "https://slack-status.com"
        case .meta: string = "https://metastatus.com"
        case .metaOrgs(let ids): string = "https://metastatus.com/\(ids.first ?? "")"
        case .azureDevOps: string = "https://status.dev.azure.com"
        case .probe(let endpoints): string = endpoints.first?.url ?? ""
        case .xDeveloper: string = "https://developer.x.com/status"
        case .microsoft365: string = "https://status.cloud.microsoft"
        case .playstation: string = "https://status.playstation.com"
        case .nintendo: string = "https://www.nintendo.co.jp/netinfo/en_US/index.html"
        case .heroku: string = "https://status.heroku.com"
        case .zendesk: string = "https://status.zendesk.com"
        }
        return URL(string: string) ?? URL(string: "https://example.com")!
    }
}

struct Endpoint: Hashable, Sendable {
    let name: String
    let url: String

    init(_ name: String, _ url: String) {
        self.name = name
        self.url = url
    }
}

struct Service: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let category: Category
    let domain: String
    let source: Source
    let tint: UInt32
    let glyph: String?

    init(_ name: String, _ category: Category, _ domain: String, _ source: Source, _ tint: UInt32, glyph: String? = nil) {
        self.id = name.lowercased()
        self.name = name
        self.category = category
        self.domain = domain
        self.source = source
        self.tint = tint
        self.glyph = glyph
    }

    var monogram: String {
        switch name {
        case "Amazon Web Services": return "aws"
        case "Microsoft 365": return "365"
        case "1Password": return "1P"
        default: break
        }
        let words = name.split(whereSeparator: { " .-".contains($0) }).filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        guard let first = words.first else { return "?" }
        if words.count > 1, name.contains(" ") {
            return String(first.prefix(1)) + String(words[1].prefix(1))
        }
        if first.count <= 3, first == first.uppercased() { return String(first) }
        if let inner = first.dropFirst().first(where: { $0.isUppercase || $0.isNumber }) {
            return String(first.prefix(1)) + String(inner)
        }
        return String(first.prefix(2))
    }
}
