import Foundation

enum FetchError: Error {
    case badResponse
    case unreadable
}

enum Fetcher {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Fresnel/0.1",
            "Accept": "application/json, application/xml, text/xml, */*"
        ]
        return URLSession(configuration: configuration)
    }()

    static func data(_ string: String) async throws -> Data {
        guard let url = URL(string: string) else { throw FetchError.badResponse }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw FetchError.badResponse
        }
        return data
    }

    static func json<T: Decodable>(_ type: T.Type, _ string: String) async throws -> T {
        try JSONDecoder().decode(type, from: try await data(string))
    }

    static func report(for service: Service) async throws -> Report {
        switch service.source {
        case .statuspage(let host): try await statuspage(host)
        case .statuspageBasic(let host): try await statuspageBasic(host)
        case .instatus(let host): try await instatus(host)
        case .betterstack(let host): try await betterstack(host)
        case .feed(let url): try await feed(url)
        case .google(let base): try await google(base)
        case .aws: try await aws()
        case .apple(let developer): try await apple(developer: developer)
        case .slack: try await slack()
        case .meta: try await meta()
        case .metaOrgs(let ids): try await meta(only: ids)
        case .azureDevOps: try await azureDevOps()
        case .probe(let endpoints): try await probe(endpoints)
        case .xDeveloper: try await xDeveloper()
        case .microsoft365: try await microsoft365()
        case .playstation: try await playstation()
        case .nintendo: try await nintendo()
        case .heroku: try await heroku()
        case .zendesk: try await zendesk()
        }
    }
}

enum Parse {
    static func date(_ string: String?) -> Date? {
        guard let string = string?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else { return nil }
        if let date = try? Date(string, strategy: .iso8601) { return date }
        if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    static func plain(_ html: String?) -> String? {
        guard var text = html else { return nil }
        text = text.replacing(/<br\s*\/?>|<\/p>|<\/li>/.ignoresCase(), with: "\n")
        text = text.replacing(/<[^>]+>/, with: "")
        for (entity, value) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "] {
            text = text.replacing(entity, with: value)
        }
        text = text.replacing(/[ \t]+/, with: " ").replacing(/\n\s*\n+/, with: "\n")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func stage(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let spaced = raw.replacing("_", with: " ").lowercased()
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}

extension Report {
    static func from(incidents: [Incident], pastIncidents: [Incident] = [], components: [Component] = [], floor: StatusLevel = .operational) -> Report {
        let level = max(floor, incidents.map(\.level).max() ?? .operational, components.map(\.level).max() ?? .operational)
        let summary: String
        if level == .operational {
            summary = String(localized: "All systems operational")
        } else if let first = incidents.max(by: { $0.level < $1.level }) {
            summary = first.title
        } else {
            let affected = components.filter { $0.level > .operational }
            summary = affected.count == 1 ? "\(affected[0].name): \(affected[0].level.phrase.lowercased())" : String(localized: "\(affected.count) components affected")
        }
        return Report(level: level, summary: summary, incidents: incidents, pastIncidents: pastIncidents, components: components)
    }
}
