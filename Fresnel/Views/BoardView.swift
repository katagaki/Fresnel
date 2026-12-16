import SwiftUI

enum AppTab: Hashable {
    case favorites, feed, browse
}

struct BoardView: View {
    @State private var selection = AppTab.favorites

    var body: some View {
        TabView(selection: $selection) {
            Tab("Favorites", systemImage: "star", value: .favorites) {
                FavoritesView(selection: $selection)
            }
            Tab("Feed", systemImage: "clock", value: .feed) {
                FeedView(selection: $selection)
            }
            Tab("Browse", systemImage: "square.grid.2x2", value: .browse) {
                BrowseView()
            }
        }
    }
}

private struct Board<Content: View>: View {
    var title: LocalizedStringKey
    var subtitle: Text?
    var refresh: (() async -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            let base = ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationDestination(for: Service.self) { ServiceDetailView(service: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    MoreMenu()
                }
            }
            Group {
                if let subtitle {
                    base.navigationSubtitle(subtitle)
                } else {
                    base
                }
            }
            .modifier(RefreshModifier(refresh: refresh))
        }
    }
}

private struct RefreshModifier: ViewModifier {
    var refresh: (() async -> Void)?

    func body(content: Content) -> some View {
        if let refresh {
            content.refreshable { await refresh() }
        } else {
            content
        }
    }
}

struct FavoritesView: View {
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

    var body: some View {
        let favorites = store.favoriteServices
        Board(title: "Favorites", subtitle: favorites.isEmpty ? nil : subtitle, refresh: { await store.refresh() }) {
            if !favorites.isEmpty {
                FavoritesSummary()
                TileGrid(services: favorites, mode: .status)
            }
        }
        .overlay {
            if favorites.isEmpty {
                ContentUnavailableView {
                    Label("No Favorites", systemImage: "star")
                } description: {
                    Text("Find the services you use in Browse and tap them to add them here.")
                } actions: {
                    Button("Browse Services") { selection = .browse }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color(.systemBackground))
                }
            }
        }
    }
}

private struct FavoritesSummary: View {
    @Environment(StatusStore.self) private var store

    var body: some View {
        let troubled = store.troubledFavorites
        Text(headline(troubled))
            .font(.title2.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headline(_ troubled: [Service]) -> String {
        if store.reports.isEmpty, store.isRefreshing { return String(localized: "Checking your services") }
        switch troubled.count {
        case 0: return String(localized: "Everything is up")
        case 1: return String(localized: "\(troubled[0].name) has problems")
        case 2: return String(localized: "\(troubled[0].name) and \(troubled[1].name) have problems")
        default: return String(localized: "\(troubled[0].name) and \(troubled.count - 1) others have problems")
        }
    }
}

private struct TileSection: View {
    var title: String
    var services: [Service]

    var body: some View {
        if !services.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title3.weight(.semibold))
                TileGrid(services: services, mode: .picker)
            }
        }
    }
}

struct BrowseView: View {
    @Environment(StatusStore.self) private var store
    @State private var query = ""

    var body: some View {
        let matches = store.services.filter { $0.name.localizedStandardContains(query) }
        Board(title: "Browse") {
            if query.isEmpty {
                ForEach(Category.allCases) { category in
                    TileSection(title: category.title, services: store.services.filter { $0.category == category })
                }
            } else {
                TileGrid(services: matches, mode: .picker)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .overlay {
            if !query.isEmpty, matches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}
