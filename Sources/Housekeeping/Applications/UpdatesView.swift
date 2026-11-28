import HousekeepingCore
import SwiftUI

/// Available updates per app, linked to their source. Checks only when the user clicks.
struct UpdatesView: View {
    let model: UpdatesModel
    let apps: [AppRecord]
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.state {
            case .idle: intro.transition(.blurFade)
            case .checking(let done, let total): checking(done, total).transition(.blurFade)
            case .done(let report): ReportView(model: model, apps: apps, report: report).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: phaseKey)
    }

    /// Changes only when the screen changes (not on every progress tick).
    private var phaseKey: Int {
        switch model.state {
        case .idle: 0
        case .checking: 1
        case .done(let report): 2 + Int(report.checkedAt.timeIntervalSinceReferenceDate)
        }
    }

    private var intro: some View {
        let feeds = apps.filter { !$0.isAppStore && $0.sparkleFeed != nil }.count
        let store = apps.filter(\.isAppStore).count
        return VStack(spacing: 0) {
            Spacer(minLength: 16)
            AppsHero(symbol: "arrow.down.app", behind: ["dot.radiowaves.up.forward", "mug"], tileSize: 76,
                     title: "Check for updates", titleFont: TypeScale.title,
                     claim: "Asks each developer's update feed and Homebrew when you click, then links you to the update. Nothing is downloaded or installed.",
                     pills: [("dot.radiowaves.up.forward", "\(feeds) with an update feed"),
                             ("bag", "\(store) from the App Store"),
                             ("mug", model.homebrewInstalled ? "Homebrew found" : "No Homebrew")]) {
                Button("Check for Updates") { model.check(apps) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, Metrics.page)
            }
            Spacer(minLength: 16)
        }
        .padding(.horizontal, Metrics.page)
    }

    /// M25 (research §4.8): the feed check has a total, so a small determinate ring sits beside the count; Homebrew
    /// is asked after the feeds and has none, so only that step reads as a working label (the count never sweeps).
    /// The hero is the one indeterminate motion here: the ring's symbol holds still.
    private func checking(_ done: Int, _ total: Int) -> some View {
        let askingHomebrew = total == 0 || (done >= total && model.homebrewInstalled)
        return VStack(spacing: 0) {
            Spacer()
            WorkingHero(symbol: "arrow.down.app", tint: ModuleStyle.of(.applications).accent)
            Text("Checking for updates…")
                .font(TypeScale.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 30) // tuned: between stateTop and stateInset
            HStack(spacing: Metrics.compact) {
                CheckRing(fraction: total == 0 ? 1 : Double(done) / Double(total)) // no feeds: that step is done
                if askingHomebrew {
                    Text("Asking Homebrew…").workingText()
                } else {
                    Text("\(done) of \(total) update feeds").rollingNumber(Double(done))
                }
            }
            .font(TypeScale.body)
            .foregroundStyle(Palette.secondary)
            .monospacedDigit()
            .padding(.top, Metrics.header)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Update check progress")
            .accessibilityValue(askingHomebrew ? "Asking Homebrew" : "\(done) of \(total)")
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// A 28-pt determinate ring with a still refresh symbol inside: the hero is the one indeterminate motion on the
/// screen, the ring is the live truth (research §3). Ring snaps under Reduce Motion.
private struct CheckRing: View {
    let fraction: Double
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let tint = fraction >= 1 ? Palette.mint : ModuleStyle.of(.applications).accent
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : Motion.screen, value: fraction)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(TypeScale.captionStrong)
                .foregroundStyle(tint)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

/// The report: a hero count in the page header, then one glass panel with a section per kind of answer.
private struct ReportView: View {
    let model: UpdatesModel
    let apps: [AppRecord]
    let report: UpdateReport

    var body: some View {
        Group {
            if report.updates.isEmpty && report.appStoreApps.isEmpty && report.failures.isEmpty && homebrewFailure == nil {
                AppsEmptyState(symbol: "checkmark.seal", tint: Palette.mint, title: "Nothing to update", count: "0 updates",
                               message: "Every app with an update feed\(model.homebrewInstalled ? " or from Homebrew" : "") "
                                   + "has its latest version. Check again another day.")
            } else {
                ScrollView {
                    panel
                        .padding(.horizontal, Metrics.page)
                        .padding(.top, Metrics.header) // the header's fade ends here
                        .padding(.bottom, Metrics.section)
                }
            }
        }
        .pageHeader { header }
    }

    private var header: some View {
        let style = ModuleStyle.of(.applications)
        let count = report.updates.count
        return PageHeader(subtitle: "Checked \(report.checkedAt.formatted(date: .omitted, time: .shortened)) · \(report.upToDate.count) up to date · links open in your browser or the App Store",
                          accent: style.accent, eyebrow: (style.symbol, style.title)) {
            Text(count == 0 ? "Everything checked is up to date" : "\(count) update\(count == 1 ? "" : "s") available")
                .font(TypeScale.display)
                .monospacedDigit()
        } actions: {
            Button("Check Again") { model.check(apps) }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private var homebrewFailure: UpdateFailure? {
        if case .failure(let failure)? = report.homebrew { return failure }
        return nil
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Metrics.pair) {
            if !report.updates.isEmpty {
                AppsColumnCaption(text: "Available", first: true)
                ForEach(Array(report.updates.enumerated()), id: \.element.id) { index, update in
                    UpdateRow(model: model, update: update)
                        .staggeredAppear(index < 12 ? index : 0)
                }
            }
            if !report.appStoreApps.isEmpty {
                AppsColumnCaption(text: "App Store", first: report.updates.isEmpty)
                appStore.staggeredAppear(min(report.updates.count, 12))
            }
            let failures = report.failures + (homebrewFailure.map { [$0] } ?? [])
            if !failures.isEmpty {
                AppsColumnCaption(text: "Couldn't check", first: report.updates.isEmpty && report.appStoreApps.isEmpty)
                ForEach(failures) { failure in
                    ListRow(title: failure.name, subtitle: failure.reason,
                            icon: .tile("exclamationmark.triangle", Palette.warning), iconSize: 30)
                        .accessibilityElement(children: .combine)
                }
                .staggeredAppear(min(report.updates.count + 1, 12))
            }
        }
        .padding(Metrics.control)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.cardRadius)
    }

    private var appStore: some View {
        let count = report.appStoreApps.count
        return ListRow(title: "\(count) app\(count == 1 ? "" : "s") from the App Store",
                       subtitle: report.appStoreApps.map(\.name).sorted().joined(separator: ", "),
                       icon: .tile("bag", ModuleStyle.of(.applications).accent), iconSize: 34, minHeight: 52) {
            EmptyView()
        } trailing: {
            Button("Open App Store Updates") { model.open(UpdatesModel.appStoreUpdates) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .accessibilityElement(children: .contain)
    }
}

/// One update: icon, name over source · release date · download size, the version change as its one chip, a "…"
/// menu for release notes, and one primary link. The notes fold out below.
private struct UpdateRow: View {
    let model: UpdatesModel
    let update: AppUpdate

    var body: some View {
        let showNotes = model.expandedNotes.contains(update.id)
        VStack(alignment: .leading, spacing: 0) {
            ListRow(title: update.name, subtitle: details, minHeight: 56) {
                icon
            } trailing: {
                versionPill
                if let notes = update.releaseNotesLink {
                    Menu {
                        Button("Release Notes") { model.open(notes) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(TypeScale.label.weight(.semibold))
                            .foregroundStyle(Palette.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Palette.cream.opacity(0.07)))
                            .contentShape(Circle())
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("More")
                    .accessibilityLabel("More for \(update.name)")
                }
                if let link = update.link {
                    Button(update.source == .homebrew ? "Homebrew Page" : "Get Update") { model.open(link) }
                        .buttonStyle(PrimaryButtonStyle())
                        .help(link.absoluteString)
                }
            }
            if let notes = update.notes {
                DisclosureGroup(isExpanded: Binding(get: { showNotes }, set: { open in
                    if open { model.expandedNotes.insert(update.id) } else { model.expandedNotes.remove(update.id) }
                })) {
                    Text(notes)
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.top, Metrics.tight)
                } label: {
                    Text(update.source == .homebrew ? "How to update" : "What's new")
                        .font(TypeScale.caption.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.leading, 52) // tuned: lines up under the icon column
                .padding(.trailing, Metrics.inner)
                .padding(.bottom, Metrics.compact)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(update.name)
    }

    @ViewBuilder private var icon: some View {
        if let path = update.appPath {
            AppBundleIcon(url: URL(fileURLWithPath: path), size: 34)
                .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)
        } else {
            IconTile(symbol: "shippingbox", accent: IconTile.neutral, size: 34)
        }
    }

    /// Current → new version on a quiet capsule; the new version in mint.
    private var versionPill: some View {
        HStack(spacing: Metrics.inset) {
            Text(update.currentVersion ?? "?").foregroundStyle(Palette.secondary)
            Image(systemName: "arrow.right")
                .font(TypeScale.badge)
                .foregroundStyle(ModuleStyle.of(.applications).accent)
            Text(update.newVersion ?? "?").fontWeight(.semibold).foregroundStyle(Palette.mint)
        }
        .font(TypeScale.mono)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, Metrics.control)
        .padding(.vertical, Metrics.tight)
        .background(Capsule().fill(Palette.cream.opacity(0.07)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Version \(update.currentVersion ?? "unknown") to \(update.newVersion ?? "unknown")")
    }

    private var details: String {
        var parts = [update.source.rawValue]
        if let date = update.date { parts.append("Released \(Format.date(date))") }
        if let size = update.size { parts.append("Download \(Format.bytes(size))") }
        if update.appPath == nil { parts.append("From Homebrew, not in Applications") }
        if update.date == nil && update.size == nil && update.appPath != nil { parts.append("No release date or size published") }
        return parts.joined(separator: " · ")
    }
}
