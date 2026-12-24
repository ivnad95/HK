import HousekeepingCore
import SwiftUI

/// Page header | facets and the app list (expandable to components) | bottom bar with Uninstall.
struct UninstallerView: View {
    @Bindable var model: UninstallerModel
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @State private var showingFilters = false

    var body: some View {
        ZStack {
            switch model.step {
            case .list, .preparing: list.transition(.blurFade)
            case .quitting, .moving: UninstallProgressView(model: model).transition(.blurFade)
            case .summary: UninstallSummaryView(model: model).transition(.blurFade)
            case .quitFailed(let names): QuitFailedView(model: model, names: names).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.step)
        .sheet(item: Binding(get: { model.pendingPlans.map(PendingUninstall.init) },
                             set: { if $0 == nil { model.pendingPlans = nil } })) { pending in
            UninstallConfirmSheet(model: model, plans: pending.plans)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: Metrics.inner) {
                if !model.unreadableFolders.isEmpty {
                    PermissionBanner()
                }
                GeometryReader { geometry in
                    if geometry.size.width < 760 {
                        VStack(alignment: .leading, spacing: Metrics.compact) {
                            Button { showingFilters.toggle() } label: {
                                Label("Filters · " + facetTitle, systemImage: "line.3.horizontal.decrease.circle")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .popover(isPresented: $showingFilters) {
                                FacetColumn(model: model).frame(width: 240, height: 360).reviewPanel()
                                    .padding(Metrics.inner)
                            }
                            appColumn.frame(maxWidth: .infinity, maxHeight: .infinity).reviewPanel()
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("Apps")
                        }
                    } else {
                        HStack(spacing: Metrics.inner) {
                            FacetColumn(model: model).frame(width: 220).reviewPanel()
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("Filters")
                            appColumn.frame(maxWidth: .infinity).reviewPanel()
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("Apps")
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.inner)
            bottomBar
                .padding(.horizontal, Metrics.inner)
                .padding(.vertical, Metrics.inner)
        }
        .overlay {
            if model.step == .preparing {
                HStack(spacing: Metrics.inner) {
                    WorkingSpinner()
                    Text("Collecting related files…").font(TypeScale.bodyEmphasis).workingText()
                }
                .padding(.horizontal, 22) // tuned
                .padding(.vertical, Metrics.section)
                .glassSurface(cornerRadius: Metrics.glassRadius)
                .accessibilityElement(children: .combine)
                .transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: model.step == .preparing)
        // ⌘⌫ (M26 D10): the same confirm sheet as the Uninstall… button.
        .focusedSceneValue(\.trashCommand, ScreenCommand(title: "Uninstall Selected Apps…",
                                                       enabled: !model.selection.isEmpty && model.step != .preparing) {
            model.requestUninstall()
        })
    }

    // MARK: Header

    private var header: some View {
        let style = ModuleStyle.of(.applications)
        let count = model.apps.count
        return PageHeader(subtitle: subtitle, accent: style.accent, eyebrow: (style.symbol, style.title),
                          workingNote: model.measuringSizes ? "measuring sizes…" : nil) {
            Text(count == 1 ? "1 app" : "\(count) apps")
                .font(TypeScale.page)
                .monospacedDigit()
                .rollingNumber(Double(count))
        } actions: {
            AppsHeaderSearch(prompt: "Search apps", text: $model.search)
            Menu {
                Picker("Sort by", selection: $model.sort) {
                    ForEach(UninstallerModel.SortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.sort.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .accessibilityLabel("Sort")
            .accessibilityValue(model.sort.rawValue)
            Button { model.reload() } label: {
                Image(systemName: "arrow.clockwise").font(TypeScale.bodyStrong)
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Rescan")
            .accessibilityLabel("Rescan")
        }
        .padding(.horizontal, -Metrics.page + 16) // the columns sit 12 pt from the edge; the header lines up with them
    }

    private var subtitle: String {
        let total = model.apps.reduce(Int64(0)) { $0 + $1.allocatedSize }
        var parts = ["\(Format.bytes(total)) in total"]
        if !model.measuringSizes {
            let unused = model.count(in: .unused)
            if unused > 0 { parts.append("\(unused) not opened for 90 days") }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Apps

    private var appColumn: some View {
        let apps = model.visibleApps
        return Group {
            if apps.isEmpty {
                AppsEmptyState(symbol: model.search.isEmpty ? "square.grid.2x2" : "magnifyingglass",
                               tint: Palette.tertiary, title: model.search.isEmpty ? "No apps here" : "No matches",
                               count: "0 apps",
                               message: model.search.isEmpty
                                   ? (model.apps.isEmpty ? "No apps were found in Applications. Rescan to look again."
                                                         : "Nothing in this group. Choose All Apps on the left.")
                                   : "No app matches \u{201C}\(model.search)\u{201D}. Check the spelling or clear the search.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Metrics.pair) {
                        AppsColumnCaption(text: facetTitle, first: true)
                        ForEach(apps) { app in
                            // The row gets its flags as values, so a toggle re-runs one row, not every row (M26 P20).
                            AppRow(model: model, app: app, selected: model.selection.contains(app.id),
                                   expanded: model.expanded.contains(app.id), running: model.runningIDs.contains(app.id))
                                .equatable()
                        }
                    }
                    .padding(Metrics.inset)
                }
            }
        }
    }

    private var facetTitle: String {
        switch model.facet {
        case .all: "All Apps"
        case .unused: "Unused"
        case .suspicious: "Suspicious"
        case .selected: "Selected"
        case .appStore: "App Store"
        case .otherSources: "Other Sources"
        case .vendor(let key): model.vendors.first { $0.id == key }?.name ?? "Vendor"
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        let count = model.selection.count
        let apps = count == 1 ? "1 app" : "\(count) apps"
        return GlassGroup(spacing: Metrics.gap) {
            HStack(spacing: Metrics.inset) {
                HStack(spacing: Metrics.inner) {
                    Image(systemName: count == 0 ? "circle.dashed" : "checkmark.circle.fill")
                        .font(TypeScale.lead)
                        .foregroundStyle(count == 0 ? Palette.tertiary : Palette.amber)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(count == 0 ? "No apps selected" : "\(apps) selected · \(Format.bytes(model.selectedSize))")
                        .font(TypeScale.bodyStrong)
                        .monospacedDigit()
                        .rollingNumber(Double(model.selectedSize))
                        .accessibilityLabel("Selection")
                        .accessibilityValue(count == 0 ? "No apps selected" : "\(apps), \(Format.bytes(model.selectedSize))")
                    Spacer(minLength: 8)
                    Label("Apps are asked to quit first, then go to the \(TrashWording.name) with their files", systemImage: "arrow.uturn.backward")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                }
                .padding(.leading, Metrics.section)
                .padding(.trailing, Metrics.gap)
                .frame(height: 40)
                .glassCapsule()
                Button("Uninstall…") { model.requestUninstall() }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(height: 40)
                    .disabled(count == 0 || model.step == .preparing)
                    .accessibilityHint(count == 0 ? "Select apps first" : "Asks for confirmation before moving anything")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }
}

struct PendingUninstall: Identifiable {
    let plans: [UninstallPlan]
    var id: String { plans.map(\.id).joined(separator: "|") }
}

/// Left column: all / unused / suspicious / selected, stores, vendors.
private struct FacetColumn: View {
    let model: UninstallerModel
    @Namespace private var highlight
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pair) {
                AppsColumnCaption(text: "Show", first: true)
                row(.all, "All Apps", "square.grid.2x2")
                row(.unused, "Unused", "moon.zzz", help: "Not opened for more than 90 days")
                row(.suspicious, "Suspicious", "exclamationmark.shield", help: "Unsigned or ad-hoc signed")
                row(.selected, "Selected", "checkmark.circle")
                AppsColumnCaption(text: "Source")
                row(.appStore, "App Store", "bag")
                row(.otherSources, "Other Sources", "globe")
                AppsColumnCaption(text: "Vendor")
                if model.vendors.isEmpty {
                    Text("None yet").font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .padding(.horizontal, Metrics.control).padding(.vertical, Metrics.tight)
                }
                ForEach(model.vendors) { vendor in
                    row(.vendor(vendor.id), vendor.name, vendorSymbol(vendor.id), count: vendor.count)
                }
            }
            .padding(Metrics.inset)
        }
    }

    private func vendorSymbol(_ key: String) -> String {
        switch key {
        case "status:apple": "apple.logo"
        case "status:unsigned", "status:adHoc": "exclamationmark.shield"
        case "status:unreadable": "questionmark.circle"
        default: "building.2"
        }
    }

    private func row(_ facet: UninstallerModel.Facet, _ title: String, _ symbol: String,
                     count: Int? = nil, help: String? = nil) -> some View {
        let focused = model.facet == facet
        let total = count ?? model.count(in: facet)
        let accent = ModuleStyle.of(.applications).accent
        return Button {
            Motion.perform(reduceMotion, Motion.snappy) { model.facet = facet }
        } label: {
            ListRow(title: title, icon: .tile(symbol, accent), iconSize: 24, selected: focused, accent: accent,
                    minHeight: 40, selection: highlight) {
                EmptyView()
            } trailing: {
                Badge(text: "\(total)", tint: focused ? accent : Palette.cream)
            }
        }
        .buttonStyle(.plain)
        .help(help ?? title)
        .accessibilityLabel("\(title), \(total) apps")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}
