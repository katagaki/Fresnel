import SwiftUI

extension StatusLevel {
    var color: Color {
        switch self {
        case .operational: .green
        case .maintenance: .blue
        case .minor: .orange
        case .major, .critical: .red
        }
    }

    var symbol: String {
        switch self {
        case .operational: "circle.fill"
        case .maintenance: "wrench.adjustable.fill"
        case .minor: "exclamationmark.triangle.fill"
        case .major: "exclamationmark.octagon.fill"
        case .critical: "xmark.octagon.fill"
        }
    }
}

struct StatusMark: View {
    var state: ServiceState

    var body: some View {
        Group {
            switch state {
            case .checking:
                ProgressView().controlSize(.small)
            case .unavailable:
                Image(systemName: "circle.dashed")
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Status unavailable")
            case .known(let level):
                Image(systemName: level.symbol)
                    .font(level == .operational ? .system(size: 10) : .body)
                    .foregroundStyle(level.color)
                    .accessibilityLabel(level.phrase)
            }
        }
        .frame(width: 24)
    }
}

struct ServiceIcon: View {
    var service: Service
    var size: CGFloat = 60

    var body: some View {
        let red = Double((service.tint >> 16) & 0xFF) / 255
        let green = Double((service.tint >> 8) & 0xFF) / 255
        let blue = Double(service.tint & 0xFF) / 255
        let light = 0.299 * red + 0.587 * green + 0.114 * blue > 0.68
        let ink = light ? Color.black.opacity(0.82) : .white
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Color(red: red, green: green, blue: blue))
            .overlay {
                if let glyph = service.glyph {
                    Image(glyph)
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .foregroundStyle(ink)
                        .frame(width: size * 0.54, height: size * 0.54)
                } else {
                    let monogram = service.monogram
                    Text(monogram)
                        .font(.system(size: size * (monogram.count > 2 ? 0.34 : 0.44), weight: .bold))
                        .tracking(-size * 0.015)
                        .foregroundStyle(ink)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .padding(.horizontal, size * 0.08)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

enum TileMode {
    case status, picker
}

private struct TileLabel: View {
    var service: Service
    var dimmed = false

    var body: some View {
        VStack(spacing: 6) {
            ServiceIcon(service: service)
                .opacity(dimmed ? 0.35 : 1)
            Text(service.name)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(dimmed ? .secondary : .primary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}

private struct CornerBadge: View {
    var symbol: String
    var color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(color, in: .circle)
            .padding(2.5)
            .background(Color(.systemGroupedBackground), in: .circle)
    }
}

struct StatusTile: View {
    @Environment(StatusStore.self) private var store
    var service: Service

    var body: some View {
        let state = store.state(of: service)
        NavigationLink(value: service) {
            TileLabel(service: service, dimmed: dimmed(state))
                .overlay(alignment: .top) {
                    badge(state).offset(x: 30, y: -7)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(service.name), \(label(state))")
        .contextMenu {
            Button("Remove from Favorites", systemImage: "star.slash") {
                store.toggleFavorite(service)
            }
            Link(destination: service.source.page) {
                Label("Open Status Page", systemImage: "safari")
            }
        }
    }

    private func dimmed(_ state: ServiceState) -> Bool {
        if case .known = state { return false }
        return true
    }

    private func label(_ state: ServiceState) -> String {
        switch state {
        case .checking: String(localized: "checking")
        case .unavailable: String(localized: "status unavailable")
        case .known(let level): level.phrase
        }
    }

    @ViewBuilder
    private func badge(_ state: ServiceState) -> some View {
        if case .known(let level) = state, level > .operational {
            let symbol = switch level {
            case .maintenance: "wrench.adjustable.fill"
            case .critical: "xmark"
            default: "exclamationmark"
            }
            CornerBadge(symbol: symbol, color: level.color)
        }
    }
}

struct PickerTile: View {
    @Environment(StatusStore.self) private var store
    var service: Service

    var body: some View {
        let favorite = store.favorites.contains(service.id)
        NavigationLink(value: service) {
            TileLabel(service: service)
                .overlay(alignment: .top) {
                    if favorite {
                        CornerBadge(symbol: "star.fill", color: .yellow).offset(x: 30, y: -7)
                    }
                }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: favorite)
        .accessibilityLabel(service.name)
        .accessibilityValue(favorite ? String(localized: "In Favorites") : "")
        .contextMenu {
            let label: LocalizedStringKey = favorite ? "Remove from Favorites" : "Add to Favorites"
            Button(label, systemImage: favorite ? "star.slash" : "star") {
                store.toggleFavorite(service)
            }
            Link(destination: service.source.page) {
                Label("Open Status Page", systemImage: "safari")
            }
        }
    }
}

struct TileGrid: View {
    var services: [Service]
    var mode: TileMode

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8, alignment: .top)], spacing: 18) {
            ForEach(services) { service in
                switch mode {
                case .status: StatusTile(service: service)
                case .picker: PickerTile(service: service)
                }
            }
        }
    }
}
