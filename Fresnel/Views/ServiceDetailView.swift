import SwiftUI

struct ServiceDetailView: View {
    @Environment(StatusStore.self) private var store
    var service: Service

    var body: some View {
        let report = store.reports[service.id]
        let favorite = store.favorites.contains(service.id)
        List {
            Section {
                header(report)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
            }
            if let report {
                let active = report.incidents.filter { $0.level > .operational }
                let notices = report.incidents.filter { $0.level == .operational }
                let affected = report.components.filter { $0.level > .operational }
                if !active.isEmpty {
                    Section("Active Incidents") {
                        ForEach(active) { IncidentRow(incident: $0) }
                    }
                }
                if !notices.isEmpty {
                    Section("Notices") {
                        ForEach(notices) { IncidentRow(incident: $0) }
                    }
                }
                if !affected.isEmpty {
                    Section("Affected Components") {
                        ForEach(affected) { ComponentRow(component: $0) }
                    }
                }
                if !report.components.isEmpty {
                    Section {
                        NavigationLink {
                            ComponentList(components: report.components)
                                .navigationTitle("Components")
                                .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            LabeledContent("All Components", value: report.components.count.formatted())
                        }
                    }
                }
            }
            Section {
                Link(destination: service.source.page) {
                    Label("Open Status Page", systemImage: "safari")
                }
                LabeledContent("Source", value: service.source.label)
                if let report {
                    LabeledContent("Checked") {
                        Text(report.fetchedAt, format: .relative(presentation: .named))
                    }
                }
            }
        }
        .navigationTitle(service.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh(service) }
        .task {
            if let report = store.reports[service.id], Date().timeIntervalSince(report.fetchedAt) < 120 { return }
            await store.refresh(service)
        }
        .toolbar {
            let label: LocalizedStringKey = favorite ? "Remove from Favorites" : "Add to Favorites"
            Button(label, systemImage: favorite ? "star.fill" : "star") {
                store.toggleFavorite(service)
            }
        }
    }

    private func header(_ report: Report?) -> some View {
        HStack(spacing: 14) {
            ServiceIcon(service: service, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(service.name)
                    .font(.title2.weight(.semibold))
                switch store.state(of: service) {
                case .checking:
                    Text("Checking").foregroundStyle(.secondary)
                case .unavailable:
                    Text("Status unavailable").foregroundStyle(.secondary)
                case .known(let level):
                    HStack(spacing: 5) {
                        Image(systemName: level.symbol).font(.footnote)
                        Text(level.phrase)
                    }
                    .foregroundStyle(level.color)
                    .font(.subheadline.weight(.medium))
                }
            }
        }
    }
}

struct IncidentRow: View {
    @Environment(\.openURL) private var openURL
    var incident: Incident

    var body: some View {
        Button {
            if let url = incident.url { openURL(url) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(incident.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    if incident.level > .operational {
                        Image(systemName: incident.level.symbol)
                            .foregroundStyle(incident.level.color)
                    }
                    if let stage = incident.stage {
                        Text(stage)
                    }
                    if let date = incident.updatedAt {
                        Text(date, format: .relative(presentation: .named))
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                if let detail = incident.detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .disabled(incident.url == nil)
    }
}

struct ComponentRow: View {
    var component: Component

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(component.name)
                if let group = component.group {
                    Text(group)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if component.level > .operational {
                Text(component.level.phrase)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            StatusMark(state: .known(component.level))
        }
    }
}

struct ComponentList: View {
    var components: [Component]
    @State private var query = ""

    var body: some View {
        List(components.filter { query.isEmpty || $0.name.localizedStandardContains(query) || ($0.group ?? "").localizedStandardContains(query) }) {
            ComponentRow(component: $0)
        }
        .searchable(text: $query)
    }
}
