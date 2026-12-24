import HousekeepingCore
import SwiftUI

/// The day-by-day list (one glass panel): a toolbar with search, the last Put Back's result,
/// then a list row per action under small-caps day captions, newest first.
struct HistoryTimelineView: View {
    @Bindable var model: HistoryModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let days = model.days
        let visibleCount = days.reduce(0) { $0 + $1.entries.count }
        VStack(spacing: 0) {
            toolbar(count: visibleCount)
            activitySummary(count: visibleCount, days: days.count, bytes: days.reduce(Int64(0)) { $0 + $1.bytesMoved })
                .padding(.horizontal, Metrics.control)
                .padding(.bottom, Metrics.control)
            Rectangle().fill(Palette.cream.opacity(0.08)).frame(height: 0.5)
            if let report = model.report {
                PutBackBanner(report: report) { Motion.perform(reduceMotion) { model.report = nil } }
                    .padding([.horizontal, .top], 10)
                    .transition(.blurFade)
            }
            if days.isEmpty {
                noMatches.transition(.blurFade)
            } else {
                list(days)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .reviewPanel()
        .animation(reduceMotion ? nil : Motion.spring, value: model.report?.id)
        .animation(reduceMotion ? nil : Motion.spring, value: visibleCount)
        .animation(reduceMotion ? nil : Motion.spring, value: model.entries.last?.id)
    }

    // These values describe the currently filtered history, not an estimate of freed disk space.
    private func activitySummary(count: Int, days: Int, bytes: Int64) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.block) {
                summaryMetric("Actions", value: String(count), symbol: "clock.arrow.circlepath")
                summaryMetric("Days shown", value: String(days), symbol: "calendar")
                summaryMetric("Moved to \(TrashWording.name)", value: Format.bytes(bytes), symbol: "trash")
            }
            VStack(alignment: .leading, spacing: Metrics.control) {
                summaryMetric("Actions", value: String(count), symbol: "clock.arrow.circlepath")
                summaryMetric("Days shown", value: String(days), symbol: "calendar")
                summaryMetric("Moved to \(TrashWording.name)", value: Format.bytes(bytes), symbol: "trash")
            }
        }
        .padding(Metrics.inner)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            shape.fill(LinearGradient(colors: [Palette.mint.opacity(0.12), Palette.cream.opacity(0.035)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(Palette.cream.opacity(0.16), lineWidth: 0.75))
        }
    }

    private func summaryMetric(_ label: String, value: String, symbol: String) -> some View {
        HStack(spacing: Metrics.control) {
            IconTile(symbol: symbol, accent: Palette.mint, size: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(label).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                Text(value).font(TypeScale.headline).monospacedDigit()
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolbar(count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.control) {
                toolbarTitle(count: count)
                Spacer(minLength: 8)
                HistorySearchField(text: $model.search)
            }
            VStack(alignment: .leading, spacing: Metrics.control) {
                toolbarTitle(count: count)
                HistorySearchField(text: $model.search)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Metrics.header)
        .padding(.trailing, Metrics.inner)
        .padding(.vertical, Metrics.control)
    }

    private func toolbarTitle(count: Int) -> some View {
        HStack(spacing: Metrics.control) {
            Text(title).font(TypeScale.headline).accessibilityAddTraits(.isHeader)
            Badge(text: count == 1 ? "1 action" : "\(count) actions")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var title: String {
        switch model.filter {
        case .all: "All actions"
        case .inTrash: "In the \(TrashWording.name)"
        case .module(let module): ModuleStyle.of(module).title
        }
    }

    private func list(_ days: [HistoryDay]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                timeline(days)
            }
            .scrollIndicators(.automatic)
            // A new action (or another filter) shows the newest line, rather than keeping the old offset.
            .onChange(of: model.entries.last?.id) { _, _ in scrollToTop(proxy) }
            .onChange(of: model.filter) { _, _ in scrollToTop(proxy) }
        }
    }

    /// After the insertion is laid out: a lazy stack keeps the visible row in place when rows are
    /// inserted above it, so an immediate `scrollTo` would be undone.
    private func scrollToTop(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            Motion.perform(reduceMotion, Motion.screen) { proxy.scrollTo(Self.topID, anchor: .top) }
        }
    }

    private static let topID = "history.top"

    private func timeline(_ days: [HistoryDay]) -> some View {
        LazyVStack(alignment: .leading, spacing: Metrics.pair) {
            Color.clear.frame(height: 0).id(Self.topID)
            ForEach(Array(days.enumerated()), id: \.element.id) { dayIndex, day in
                DayHeader(day: day, first: dayIndex == 0)
                ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                    HStack(alignment: .center, spacing: Metrics.control) {
                        ZStack {
                            Rectangle().fill(Palette.mint.opacity(0.24)).frame(width: 1)
                            Circle().fill(Palette.mint.opacity(0.16)).frame(width: 16, height: 16)
                            Circle().fill(Palette.mint).frame(width: 5, height: 5)
                        }
                        .frame(width: 18)
                        .accessibilityHidden(true)
                        HistoryRow(entry: entry, state: model.state(entry), working: model.workingEntry == entry.id) {
                            model.requestPutBack(entry)
                        }
                    }
                    // The first screenful springs in one after another; later days follow quickly.
                    .staggeredAppear(dayIndex == 0 ? index : dayIndex + 2)
                }
            }
        }
        .padding(.horizontal, Metrics.control)
        .padding(.bottom, Metrics.inner)
    }

    private var noMatches: some View {
        let trashOnly = model.filter == .inTrash && model.search.isEmpty
        return ModuleEmptyState(symbol: trashOnly ? "arrow.uturn.backward.circle" : "magnifyingglass", tint: Palette.tertiary,
                                title: trashOnly ? "Nothing to put back" : "No matching actions", // the list header counts (M22 P2-18)
                                message: trashOnly ? "Nothing from this history is still in the \(TrashWording.name)."
                                                   : "Try another search, or choose All actions on the left.")
    }
}

/// "Today", "Yesterday" or the date, with what was moved that day.
private struct DayHeader: View {
    let day: HistoryDay
    let first: Bool

    var body: some View {
        HStack {
            SectionCaption(Self.title(day.day))
            Spacer()
            if day.bytesMoved > 0 {
                Text("Moved \(Format.bytes(day.bytesMoved))")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, Metrics.control)
        .padding(.top, first ? 10 : 16)
        .padding(.bottom, Metrics.pair)
    }

    static func title(_ day: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        return sameYear ? day.formatted(style) : day.formatted(style.year())
    }
}

/// What the last Put Back did. Stays until dismissed or replaced.
private struct PutBackBanner: View {
    let report: HistoryModel.PutBackReport
    let dismiss: () -> Void
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let ok = report.failures.isEmpty
        let tint = ok ? Palette.mint : Palette.warning
        HStack(alignment: .center, spacing: Metrics.inner) {
            IconTile(symbol: ok ? "checkmark" : "exclamationmark.triangle", accent: tint, size: 30)
                .symbolEffect(.bounce, value: reduceMotion ? nil : report.id)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text(headline).font(TypeScale.bodyEmphasis)
                if let failure = report.failures.first {
                    let more = report.failures.count > 1 ? " (and \(report.failures.count - 1) more)" : ""
                    Text("\(Format.items(report.failures.count)) stayed in the \(TrashWording.name): \(failure.reason)\(more)")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.secondary)
                } else {
                    Text("Everything is back where it was.").font(TypeScale.caption).foregroundStyle(Palette.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(TypeScale.glyph.weight(.bold)).contentShape(Rectangle().inset(by: -7))
            }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.tertiary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
        }
        .padding(Metrics.control)
        .background {
            let shape = RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            shape.fill(tint.opacity(0.10)).overlay(shape.strokeBorder(tint.opacity(0.28), lineWidth: 0.75))
        }
        .accessibilityElement(children: .contain) // the message, then Dismiss
    }

    private var headline: String {
        let module = ModuleStyle.of(report.module).title
        return report.restored.isEmpty
            ? "Nothing could be put back (\(module))"
            : "Put back \(Format.items(report.restored.count)) · \(Format.bytes(report.bytes)) (\(module))"
    }
}

/// Search inside the glass panel: a quiet capsule fill, not another layer of glass.
private struct HistorySearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        HStack(spacing: Metrics.inset) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.tertiary).accessibilityHidden(true)
            // Own placeholder: the system one turns near-invisible on glass once the field has focus.
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text("Search actions").foregroundStyle(Palette.tertiary).accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .accessibilityLabel("Search actions")
            }
            .frame(width: 170)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").contentShape(Rectangle().inset(by: -5)) // ~24 pt target (M22 HT-3)
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.tertiary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.inner)
        .padding(.vertical, Metrics.inset)
        .background(Capsule().fill(Palette.cream.opacity(focused ? 0.10 : 0.07)))
        .overlay(Capsule().strokeBorder(Palette.cream.opacity(focused ? 0.22 : 0.08), lineWidth: 0.75))
        .animation(reduceMotion ? nil : Motion.quick, value: focused)
    }
}
