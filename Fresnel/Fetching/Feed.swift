import Foundation

struct FeedItem {
    var guid = ""
    var title = ""
    var link = ""
    var date = ""
    var body = ""
}

final class FeedParser: NSObject, XMLParserDelegate {
    private(set) var items: [FeedItem] = []
    private var current: FeedItem?
    private var buffer = ""

    static func items(from data: Data) -> [FeedItem] {
        let delegate = FeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        buffer = ""
        if name == "item" || name == "entry" {
            current = FeedItem()
        } else if name == "link", let href = attributes["href"], attributes["rel"] ?? "alternate" == "alternate" {
            current?.link = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        buffer += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "item", "entry":
            if let current { items.append(current) }
            current = nil
        case "guid", "id":
            if !value.isEmpty { current?.guid = value }
        case "title": current?.title = value
        case "link" where !value.isEmpty: current?.link = value
        case "pubDate", "updated", "dc:date": current?.date = value
        case "published" where current?.date.isEmpty == true: current?.date = value
        case "description", "content:encoded", "summary", "content":
            if value.count > (current?.body.count ?? 0) { current?.body = value }
        default: break
        }
        buffer = ""
    }
}

extension Fetcher {
    private static let closed = ["resolved", "completed", "has been fixed", "postmortem", "post-mortem", "back to normal", "restored", "mitigated", "closed", "operational"]
    private static let open = ["investigating", "identified", "monitoring", "in progress", "we are aware", "currently experiencing", "ongoing"]

    static func feed(_ url: String) async throws -> Report {
        let items = FeedParser.items(from: try await data(url))
        let now = Date()
        let dated = items.map { ($0, Parse.date($0.date)) }
            .sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
            .prefix(20)
        var incidents: [Incident] = []
        var pastIncidents: [Incident] = []
        for (index, pair) in dated.enumerated() {
            let (item, date) = pair
            guard let date, date <= now.addingTimeInterval(3600) else { continue }
            let age = now.timeIntervalSince(date)
            let body = Parse.plain(item.body) ?? ""
            let haystack = (body + " " + item.title).lowercased()
            let firstClosed = closed.compactMap { haystack.firstRange(of: $0)?.lowerBound }.min()
            let firstOpen = open.compactMap { haystack.firstRange(of: $0)?.lowerBound }.min()
            let active: Bool
            if let firstOpen {
                active = age < 14 * 86400 && (firstClosed == nil || firstOpen < firstClosed!)
            } else {
                active = firstClosed == nil && age < 86400 && !haystack.contains("scheduled")
            }
            let itemID = !item.guid.isEmpty ? item.guid : (!item.link.isEmpty ? item.link : "item-\(index)")
            let incident = Incident(
                id: itemID,
                title: item.title.isEmpty ? String(localized: "Incident") : item.title,
                stage: active ? nil : String(localized: "Resolved"),
                detail: body.isEmpty ? nil : String(body.prefix(600)),
                startedAt: date,
                updatedAt: date,
                resolvedAt: active ? nil : date,
                url: URL(string: item.link),
                level: haystack.contains("maintenance") ? .maintenance : .minor,
                isResolved: !active
            )
            if active {
                incidents.append(incident)
            } else {
                pastIncidents.append(incident)
            }
        }
        if incidents.isEmpty {
            return Report(level: .operational, summary: String(localized: "No active incidents"), pastIncidents: pastIncidents)
        }
        return .from(incidents: incidents, pastIncidents: pastIncidents)
    }
}
