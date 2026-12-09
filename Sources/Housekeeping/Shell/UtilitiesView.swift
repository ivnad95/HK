import HousekeepingCore
import SwiftUI

struct UtilitiesView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, Metrics.card)
                .padding(.top, Metrics.compact)
                .padding(.bottom, 84)
                .frame(maxWidth: 1_180)
                .frame(maxWidth: .infinity)
        }
        .pageHeader { header }
        .reportsDiskSpaceVisibility(model.diskSpace, as: "utilities")
    }

    @ViewBuilder private var content: some View {
        if query.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    catalogue(UtilityTool.featured)
                        .frame(minWidth: 420, maxWidth: .infinity)
                    devicePanel.frame(width: 224)
                }
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    catalogue(UtilityTool.featured)
                    devicePanel
                }
            }
        } else {
            let matches = UtilityTool.all.filter { $0.matches(query) }
            VStack(alignment: .leading, spacing: Metrics.gap) {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, minHeight: 230)
                } else {
                    toolGrid(matches)
                }
            }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.section) {
                headerTitle
                Spacer(minLength: 8)
                searchField.frame(width: 210)
            }
            VStack(alignment: .leading, spacing: Metrics.inner) {
                headerTitle
                searchField
            }
        }
        .padding(.horizontal, Metrics.card)
        .padding(.top, Metrics.inset)
        .padding(.bottom, 2)
        .frame(maxWidth: 1_180)
        .frame(maxWidth: .infinity)
    }

    private var headerTitle: some View {
        HStack(spacing: Metrics.section) {
            IconTile(symbol: "wrench.and.screwdriver.fill", accent: Palette.freeAction, size: 48, prominent: true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(ShellDestination.utilities.title)
                    .font(TypeScale.display)
                    .accessibilityAddTraits(.isHeader)
                Text("Free tools for storage, privacy and everyday Mac care.")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: Metrics.compact) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            TextField("Search tools", text: $search, prompt: Text(""))
                .textFieldStyle(.plain)
                .foregroundStyle(Palette.cream)
                .overlay(alignment: .leading) {
                    if search.isEmpty {
                        Text("Search tools…")
                            .foregroundStyle(Palette.secondary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Search tools")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.inner)
        .frame(height: 36)
        .glassSurface(cornerRadius: Metrics.rowRadius, tint: Palette.cream.opacity(0.09), interactive: true, elevation: nil)
    }

    private func catalogue(_ tools: [UtilityTool]) -> some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            toolGrid(tools)
        }
    }

    private func toolGrid(_ tools: [UtilityTool]) -> some View {
        ViewThatFits(in: .horizontal) {
            toolColumns(tools, count: 3).frame(minWidth: 380)
            toolColumns(tools, count: 2).frame(minWidth: 260)
            toolColumns(tools, count: 1)
        }
    }

    @ViewBuilder
    private func toolColumns(_ tools: [UtilityTool], count: Int) -> some View {
        if count == 3, tools.count == 6, tools.first?.destination == .module(.cleanup) {
            VStack(alignment: .leading, spacing: Metrics.compact) {
                toolButton(tools[0], featured: true)
                toolGridRow(Array(tools[1...2]), count: 2)
                toolGridRow(Array(tools[3...5]), count: 3)
            }
        } else {
            toolGridRow(tools, count: count)
        }
    }

    private func toolGridRow(_ tools: [UtilityTool], count: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.compact), count: count),
                  spacing: Metrics.compact) {
            ForEach(tools, id: \.destination) { tool in
                toolButton(tool, featured: false)
            }
        }
    }

    private func toolButton(_ tool: UtilityTool, featured: Bool) -> some View {
        Button { model.navigate(to: tool.destination) } label: {
            UtilityTile(tool: tool, featured: featured)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.destination.title)
        .accessibilityHint(tool.summary)
        .help(tool.summary)
    }

    private var devicePanel: some View {
        VStack(spacing: Metrics.compact) {
            VStack(spacing: Metrics.compact) {
                HomeMacScene3D()
                    .frame(width: 132, height: 76)
                Text("MacBook Pro")
                    .font(TypeScale.title)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.vertical, 2)

            HStack(spacing: Metrics.compact) {
                IconTile(symbol: model.settings.lastSmartCare == nil ? "sparkles" : "checkmark",
                         accent: Palette.mint, size: 32)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("System Healthy").font(TypeScale.bodyStrong)
                    Text(model.settings.lastSmartCare.map { Format.date($0) } ?? "No scan yet")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(Metrics.compact)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.mint.opacity(0.10), in: .rect(cornerRadius: Metrics.rowRadius))
            .accessibilityElement(children: .combine)

            deviceStorage
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity)
        .glassSurface(cornerRadius: Metrics.cardRadius, tint: Palette.mint.opacity(0.13), elevation: .rest)
    }

    private var deviceStorage: some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            HStack(spacing: Metrics.tight) {
                Label("Storage", systemImage: "internaldrive")
                    .font(TypeScale.bodyStrong)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let disk = model.diskSpace.disk {
                    Text(DiskSpaceFormat.bytes(disk.total))
                        .font(TypeScale.label.monospacedDigit())
                }
            }
            if let disk = model.diskSpace.disk {
                if disk.total > 0 {
                    GeometryReader { geometry in
                        Capsule().fill(Palette.mint.opacity(0.85))
                            .overlay(alignment: .leading) {
                                Rectangle().fill(LinearGradient(colors: [Palette.freeAction, Palette.amber],
                                                                 startPoint: .top, endPoint: .bottom))
                                    .frame(width: geometry.size.width * disk.usedFraction)
                            }
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.8))
                    }
                    .frame(height: 12)
                    .accessibilityHidden(true)
                }
                storageLine("Used", bytes: disk.used, tint: Palette.freeAction)
                storageLine("Available", bytes: disk.available, tint: Palette.mint)
                Text(disk.availabilityNote())
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
            } else {
                Text(model.diskSpace.snapshot == nil ? "Reading storage…" : "Storage unavailable")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(Metrics.compact)
        .background(Palette.panel, in: .rect(cornerRadius: Metrics.rowRadius))
        .accessibilityElement(children: .combine)
    }

    private func storageLine(_ title: String, bytes: Int64, tint: Color) -> some View {
        HStack(spacing: Metrics.inset) {
            Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 0)
            Text(DiskSpaceFormat.bytes(bytes)).monospacedDigit()
        }
        .font(TypeScale.caption)
    }
}

private struct UtilityTool {
    let destination: ShellDestination
    let title: String
    let emblem: OpticalUtilityEmblem.Kind
    let tint: Color
    let summary: String
    let action: String

    func matches(_ query: String) -> Bool {
        [title, destination.title, summary, action, destination.utilityDescription].contains {
            $0.localizedStandardContains(query)
        }
    }

    static let featured: [Self] = [
        .init(destination: .module(.cleanup), title: "Smart Cleanup", emblem: .cleanup, tint: Palette.freeAction,
              summary: "Review caches, logs and other rebuildable files.", action: "Run Cleanup"),
        .init(destination: .module(.myClutter), title: "Large & Old Files", emblem: .clutter, tint: Palette.pool,
              summary: "Find large, old and duplicate files.", action: "Scan Files"),
        .init(destination: .module(.performance), title: "Performance Boost", emblem: .performance, tint: Palette.turquoise,
              summary: "Review startup items and maintenance tools.", action: "Optimise"),
        .init(destination: .module(.protection), title: "Privacy Clean", emblem: .protection, tint: Palette.mint,
              summary: "Inspect privacy traces and app permissions.", action: "Clean Now"),
        .init(destination: .module(.applications), title: "Uninstaller", emblem: .applications, tint: Palette.amber,
              summary: "Review apps and their support files.", action: "Manage Apps"),
        .init(destination: .module(.spaceLens), title: "Disk Health", emblem: .atlas, tint: Palette.sunset,
              summary: "See what takes up space on your disk.", action: "Run Check")
    ]
    static let additional: [Self] = UtilitiesCatalogue.free
        .filter { destination in !featured.contains { $0.destination == destination } }
        .map { destination in
            Self(destination: destination, title: destination.title, emblem: destination.utilityEmblem,
                 tint: destination.backdropAccent, summary: destination.utilityDescription, action: "Open")
        }
    static let all = featured + additional
}

private struct UtilityTile: View {
    let tool: UtilityTool
    var featured = false

    private let shape = RoundedRectangle(cornerRadius: Metrics.glassRadius, style: .continuous)

    var body: some View {
        Group {
            if featured {
                HStack(spacing: Metrics.section) {
                    OpticalUtilityEmblem(kind: tool.emblem, accent: tool.tint, size: 48)
                    VStack(alignment: .leading, spacing: Metrics.pair) {
                        Text(tool.title)
                            .font(TypeScale.headline)
                            .foregroundStyle(Palette.cream)
                            .lineLimit(1)
                        Text(tool.summary)
                            .font(TypeScale.label)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Metrics.compact)
                    actionPill
                }
                .padding(Metrics.control)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: Metrics.tight) {
                    OpticalUtilityEmblem(kind: tool.emblem, accent: tool.tint, size: 42)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 1)
                    Text(tool.title)
                        .font(TypeScale.columnTitle)
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .minimumScaleFactor(0.68)
                    Text(tool.summary)
                        .font(TypeScale.label)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Metrics.pair)
                    actionPill
                }
                .padding(Metrics.control)
                .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            }
        }
        .glassSurface(cornerRadius: Metrics.glassRadius, tint: tool.tint.opacity(featured ? 0.20 : 0.16),
                      interactive: true, elevation: .rest)
        .contentShape(shape)
    }

    private var actionPill: some View {
        let isPrimary = tool.destination == .module(.cleanup)
        return HStack(spacing: Metrics.compact) {
            Text(tool.action).lineLimit(1).minimumScaleFactor(0.75)
            Image(systemName: "arrow.right").accessibilityHidden(true)
        }
        .font(TypeScale.captionStrong)
        .foregroundStyle(isPrimary ? Palette.onAccent : Palette.cream)
        .padding(.horizontal, Metrics.inner)
        .frame(height: 28)
        .background {
            Capsule().fill(isPrimary ? Palette.freeAction : Palette.cream.opacity(0.11))
        }
        .overlay(Capsule().strokeBorder(.white.opacity(isPrimary ? 0.35 : 0.28), lineWidth: 0.8))
    }
}

extension ShellDestination {
    var utilityDescription: String {
        switch self {
        case let .module(module): ModuleStyle.of(module).claim
        case .history: "Review past actions and put back eligible items from the \(TrashWording.name)."
        default: ""
        }
    }

    var utilityEmblem: OpticalUtilityEmblem.Kind {
        switch self {
        case .module(.cleanup), .module(.smartCare): .cleanup
        case .module(.myClutter): .clutter
        case .module(.performance): .performance
        case .module(.protection): .protection
        case .module(.applications): .applications
        case .module(.spaceLens): .atlas
        case .history: .recovery
        default: .cleanup
        }
    }
}
