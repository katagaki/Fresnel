import Foundation
import Observation

@MainActor
@Observable
final class StatusStore {
    private(set) var reports: [String: Report] = [:]
    private(set) var archive = IncidentArchive()
    private(set) var failed: Set<String> = []
    private(set) var isRefreshing = false
    private(set) var completed = 0
    private(set) var lastRefresh: Date?
    private(set) var favorites: Set<String>

    let services = Catalog.all
    private let servicesByID: [String: Service]

    private static let favoritesKey = "favorites"
    private static let cacheURL = URL.cachesDirectory.appending(path: "reports.json")
    private static let incidentsURL = URL.applicationSupportDirectory.appending(path: "incidents.json")

    init() {
        servicesByID = Dictionary(uniqueKeysWithValues: Catalog.all.map { ($0.id, $0) })
        favorites = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? [])
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cached = try? JSONDecoder().decode([String: Report].self, from: data) {
            reports = cached
            lastRefresh = cached.values.map(\.fetchedAt).max()
        }
        if let data = try? Data(contentsOf: Self.incidentsURL),
           let stored = try? JSONDecoder().decode(IncidentArchive.self, from: data) {
            archive = stored
        } else {
            for (id, report) in reports {
                archive.ingest(serviceID: id, report: report)
            }
        }
    }

    func service(for id: String) -> Service? {
        servicesByID[id]
    }

    var favoriteIncidents: [StoredIncident] {
        archive.items.filter { favorites.contains($0.serviceID) }
    }

    func state(of service: Service) -> ServiceState {
        if let report = reports[service.id] { return .known(report.level) }
        return failed.contains(service.id) ? .unavailable : .checking
    }

    var favoriteServices: [Service] {
        services.filter { favorites.contains($0.id) }
    }

    var troubledFavorites: [Service] {
        favoriteServices
            .filter { (reports[$0.id]?.level ?? .operational) >= .minor }
            .sorted { (reports[$0.id]?.level ?? .operational) > (reports[$1.id]?.level ?? .operational) }
    }

    func toggleFavorite(_ service: Service) {
        if favorites.contains(service.id) {
            favorites.remove(service.id)
        } else {
            favorites.insert(service.id)
        }
        UserDefaults.standard.set(Array(favorites), forKey: Self.favoritesKey)
        if favorites.contains(service.id), reports[service.id] == nil {
            Task { await refresh(service) }
        }
    }

    func refresh(_ service: Service) async {
        store(try? await Fetcher.report(for: service), for: service.id)
        save()
    }

    private func store(_ report: Report?, for id: String) {
        if let report {
            reports[id] = report
            archive.ingest(serviceID: id, report: report)
            failed.remove(id)
        } else {
            failed.insert(id)
            if let stale = reports[id], Date().timeIntervalSince(stale.fetchedAt) > 1800 {
                reports[id] = nil
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(reports) {
            try? data.write(to: Self.cacheURL, options: .atomic)
        }
        let dir = Self.incidentsURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(archive) {
            try? data.write(to: Self.incidentsURL, options: .atomic)
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        completed = 0
        let queue = favoriteServices
        await withTaskGroup(of: (String, Report?).self) { group in
            var iterator = queue.makeIterator()
            var running = 0
            while running < 12, let service = iterator.next() {
                group.addTask { (service.id, try? await Fetcher.report(for: service)) }
                running += 1
            }
            while let (id, report) = await group.next() {
                completed += 1
                store(report, for: id)
                if let service = iterator.next() {
                    group.addTask { (service.id, try? await Fetcher.report(for: service)) }
                }
            }
        }
        lastRefresh = Date()
        isRefreshing = false
        save()
    }
}
