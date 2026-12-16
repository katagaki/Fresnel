import SwiftUI

struct FeedView: View {
    @Environment(StatusStore.self) private var store
    @Binding var selection: AppTab

    private var subtitle: Text? {
        if store.isRefreshing {
            Text("Checking…")
        } else if let last = store.lastRefresh {
            Text("Updated \(last, format: .relative(presentation: .named))")
        } else {
            nil
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private struct DayGroup: Identifiable {
        let day: Date
        let incidents: [StoredIncident]
        var id: Date { day }
    }

    private func groupedByDate(_ incidents: [StoredIncident]) -> [DayGroup] {
        let calendar = Calendar.current
        let buckets = Dictionary(grouping: incidents) { calendar.startOfDay(for: $0.sortDate) }
        return buckets
            .map { DayGroup(day: $0.key, incidents: $0.value) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        let incidents = store.favoriteIncidents
        let groups = groupedByDate(incidents)

        NavigationStack {
            let list = List {
                ForEach(groups) { group in
                    Section(Self.dayFormatter.string(from: group.day)) {
                        ForEach(group.incidents) { item in
                            FeedIncidentRow(item: item, service: store.service(for: item.serviceID))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Feed")
            .navigationDestination(for: Service.self) { ServiceDetailView(service: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    MoreMenu()
                }
            }
            .refreshable { await store.refresh() }
            .overlay {
                if store.favorites.isEmpty {
                    ContentUnavailableView {
                        Label("No Favorites", systemImage: "star")
                    } description: {
                        Text("Find the services you use in Browse and tap them to add them here.")
                    } actions: {
                        Button("Browse Services") { selection = .browse }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Color(.systemBackground))
                    }
                } else if incidents.isEmpty {
                    ContentUnavailableView {
                        Label("No Incidents", systemImage: "checkmark.circle")
                    } description: {
                        Text("Pull to refresh to check your favorites for active and past incidents.")
                    }
                }
            }

            if !store.favorites.isEmpty, let subtitle {
                list.navigationSubtitle(subtitle)
            } else {
                list
            }
        }
    }
}

private struct FeedIncidentRow: View {
    var item: StoredIncident
    var service: Service?

    var body: some View {
        Group {
            if let service {
                NavigationLink(value: service) {
                    rowContent
                }
                .contextMenu {
                    if let url = item.url {
                        Link(destination: url) {
                            Label("Open Incident", systemImage: "safari")
                        }
                    }
                    Link(destination: service.source.page) {
                        Label("Open Status Page", systemImage: "globe")
                    }
                }
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let service {
                    ServiceIcon(service: service, size: 24)
                    Text(service.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if item.sortDate > .distantPast {
                    Text(item.sortDate, format: .dateTime.hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(item.title)
                .font(.headline)
                .foregroundStyle(.primary)

            HStack(spacing: 6) {
                if item.isResolved {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Resolved")
                    if item.level > .operational {
                        Text("·")
                        Text(item.level.phrase)
                    }
                } else {
                    Image(systemName: item.level.symbol)
                        .foregroundStyle(item.level.color)
                    Text(item.stage ?? item.level.phrase)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            if let detail = item.detail, !detail.isEmpty {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
        }
        .padding(.vertical, 2)
    }
}
