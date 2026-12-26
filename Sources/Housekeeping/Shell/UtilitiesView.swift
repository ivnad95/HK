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
                .padding(.bottom, Metrics.compact)
                .frame(maxWidth: 1_180)
                .frame(maxWidth: .infinity)
        }
        .pageHeader { header }
        .reportsDiskSpaceVisibility(model.diskSpace, as: "utilities")
    }

    @ViewBuilder private var content: some View {
        if query.isEmpty {
            HStack(alignment: .top, spacing: Metrics.gap) {
                catalogue(UtilityTool.featured)
                    .frame(maxWidth: .infinity)
                devicePanel.frame(width: 224)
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
                Text("Choose a tool to review your Mac. Nothing moves until you confirm.")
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
        let column = GridItem(.flexible(), spacing: Metrics.compact)
        return LazyVGrid(columns: [column, column, column], spacing: Metrics.compact) {
            ForEach(tools, id: \.destination) { tool in
                Button { model.navigate(to: tool.destination) } label: {
                    UtilityTile(tool: tool)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.title)
                .accessibilityHint(tool.summary)
                .help(tool.summary)
            }
        }
    }

    private var devicePanel: some View {
        VStack(spacing: Metrics.compact) {
            VStack(spacing: Metrics.compact) {
                HomeMacScene3D()
                    .frame(width: 132, height: 76)
                Text("This Mac")
                    .font(TypeScale.title)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.vertical, 2)

            HStack(spacing: Metrics.compact) {
                IconTile(symbol: "clock",
                         accent: Palette.mint, size: 32)
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    Text("System Overview").font(TypeScale.bodyStrong)
                    Text(model.settings.lastSmartCare.map { Format.date($0) } ?? "Not scanned yet")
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

    func matches(_ query: String) -> Bool {
        [title, destination.title, summary, destination.utilityDescription].contains {
            $0.localizedStandardContains(query)
        }
    }

    static let featured: [Self] = [
        .init(destination: .module(.cleanup), title: "Clean up", emblem: .cleanup, tint: Palette.freeAction,
              summary: "Review caches, logs and other rebuildable files."),
        .init(destination: .module(.myClutter), title: "Find files", emblem: .clutter, tint: Palette.pool,
              summary: "Find large, old and duplicate files."),
        .init(destination: .module(.performance), title: "Performance", emblem: .performance, tint: Palette.turquoise,
              summary: "Review startup items and maintenance tools."),
        .init(destination: .module(.protection), title: "Privacy & access", emblem: .protection, tint: Palette.mint,
              summary: "Inspect privacy traces and app permissions."),
        .init(destination: .module(.applications), title: "Manage apps", emblem: .applications, tint: Palette.amber,
              summary: "Update or uninstall apps and review leftovers."),
        .init(destination: .module(.spaceLens), title: "Storage map", emblem: .atlas, tint: Palette.sunset,
              summary: "See what takes up space on your disk.")
    ]
    static let additional: [Self] = UtilitiesCatalogue.free
        .filter { destination in !featured.contains { $0.destination == destination } }
        .map { destination in
            Self(destination: destination, title: destination.title, emblem: destination.utilityEmblem,
                 tint: destination.backdropAccent, summary: destination.utilityDescription)
        }
    static let all = featured + additional
}

private struct UtilityTile: View {
    let tool: UtilityTool

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack {
                OpticalUtilityEmblem(kind: tool.emblem, accent: tool.tint, size: 36)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(TypeScale.captionStrong)
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
            Text(tool.title).font(TypeScale.bodyStrong).foregroundStyle(Palette.cream)
            Text(tool.summary)
                .font(TypeScale.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
        .glassSurface(cornerRadius: Metrics.glassRadius, tint: tool.tint.opacity(0.12),
                      interactive: true, elevation: .rest)
        .pressable(in: RoundedRectangle(cornerRadius: Metrics.glassRadius), lift: false)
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
