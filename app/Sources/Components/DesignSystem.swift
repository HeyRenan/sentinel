import AppKit
import SwiftUI

/// Single source of truth for Sentinel's visual grammar, spacing, radii, and calm color semantics.
enum DS {
    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 12
    }

    static let borderColor = Color(nsColor: .separatorColor).opacity(0.65)
    static let surfaceColor = Color(nsColor: .controlBackgroundColor)
}

struct SurfaceCard<Content: View>: View {
    var tone: Color? = nil
    var padding: CGFloat = DS.Space.md + 2
    var hoverable: Bool = false
    @ViewBuilder var content: () -> Content
    @State private var isHovered = false

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                backgroundFill,
                in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(
                        borderStroke,
                        lineWidth: 0.75
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { hovering in
                if hoverable {
                    isHovered = hovering
                }
            }
    }

    private var backgroundFill: Color {
        if let tone {
            return tone.opacity(isHovered ? 0.095 : 0.055)
        }
        return isHovered ? Color.primary.opacity(0.035) : DS.surfaceColor
    }

    private var borderStroke: Color {
        if let tone {
            return tone.opacity(isHovered ? 0.42 : 0.24)
        }
        return isHovered ? Color.primary.opacity(0.22) : DS.borderColor
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            trailing()
                .fixedSize()
        }
    }
}

/// Unified single-row top control bar (46pt height) used consistently across data views.
struct ViewControlBar<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            content()
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: 46)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Compact inline search field used inside ViewControlBar (avoids macOS toolbar/splitview collisions).
struct InlineSearchField: View {
    @Binding var text: String
    let prompt: String
    var width: CGFloat = 190

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.tertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(tr("Clear search", pt: "Limpar busca"))
            }
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: 26)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(DS.borderColor, lineWidth: 0.75)
        )
    }
}

/// Standardized filter chip used across Events and Network views.
struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.85))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(0.14)
                                : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.32) : DS.borderColor.opacity(isHovered ? 0.9 : 0.5),
                            lineWidth: 0.75
                        )
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
    }
}

/// Unified modal sheet chrome so every sheet shares the exact same header, divider, and footer grammar.
struct SheetScaffold<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String? = nil
    var width: CGFloat = 440
    var height: CGFloat? = nil
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.md)

            Divider()

            content()

            Divider()

            HStack(spacing: DS.Space.sm) {
                footer()
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.md)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: width, height: height)
    }
}

struct MetricTile: View {
    let icon: String
    let title: String
    let value: String
    var detail: String = ""
    var alertTint: Color? = nil

    var body: some View {
        SurfaceCard(tone: alertTint, padding: DS.Space.md, hoverable: true) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(alertTint ?? Color.secondary)
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(alertTint ?? Color.primary)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct DividedCard<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        SurfaceCard(padding: 4) {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item)
                    if index < items.count - 1 {
                        Divider().opacity(0.4).padding(.horizontal, DS.Space.sm)
                    }
                }
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.11), in: Capsule())
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var detail: String = ""
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            if !detail.isEmpty {
                Text(detail)
            }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AppLogo: View {
    var size: CGFloat = 64
    private static let cached: NSImage? = {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        if let image = Self.cached {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                SentinelBrandMarkShape()
                    .fill(Color.primary, style: FillStyle(eoFill: true))
                    .padding(size * 0.2)
            }
            .frame(width: size, height: size)
        }
    }
}
