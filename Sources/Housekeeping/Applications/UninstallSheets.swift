import HousekeepingCore
import SwiftUI

/// The one confirmation before anything moves: apps, their files, size and destination, and (M14) the pre-flight: which
/// apps can go, which need the helper (shown before starting, never discovered halfway), and what can't move at all.
struct UninstallConfirmSheet: View {
    let model: UninstallerModel
    let plans: [UninstallPlan]
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var shell: AppModel?

    var body: some View {
        let check = model.preflight
        let going = check.map { Set($0.startable.map(\.id)) } ?? Set(plans.map(\.id))
        let total = check?.movableBytes ?? plans.reduce(Int64(0)) { $0 + $1.estimatedBytes }
        let items = check?.movableItemCount ?? plans.reduce(0) { $0 + $1.itemCount }
        let running = plans.filter { model.runningIDs.contains($0.app.id) && going.contains($0.id) }
        let receipts = plans.filter { going.contains($0.id) }.flatMap(\.receipts)
        VStack(alignment: .leading, spacing: Metrics.header) {
            HStack(spacing: Metrics.gap) {
                IconTile(symbol: "trash", accent: Palette.amber, size: 48, prominent: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(plans.count == 1 ? "Uninstall \(plans[0].app.name)?" : "Uninstall \(plans.count) apps?")
                        .font(TypeScale.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(check?.startable.isEmpty == true
                         ? "\(Format.items(plans.reduce(0) { $0 + $1.itemCount })) · \(Format.bytes(plans.reduce(Int64(0)) { $0 + $1.estimatedBytes })) · nothing can move yet"
                         : "\(Format.items(items)) · \(Format.bytes(total))")
                        .font(TypeScale.body)
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                        .rollingNumber(Double(total))
                }
            }
            appList(check)
            if UninstallPreflightCard.hasContent(check) {
                UninstallPreflightCard(model: model, helper: shell?.helper)
            }
            if !running.isEmpty {
                note("\(running.map(\.app.name).joined(separator: ", ")) \(running.count == 1 ? "is" : "are") running and will be asked to quit first. If an app doesn't quit, nothing is moved.",
                     symbol: "play.circle", tint: Palette.warning)
            }
            if !receipts.isEmpty {
                note("\(Format.items(receipts.count)) package receipt\(receipts.count == 1 ? "" : "s") selected. Receipts aren't files: after uninstalling you can choose to forget them (needs your administrator password, or the helper).",
                     symbol: "doc.plaintext", tint: Palette.secondary)
            }
            let shared = plans.filter { going.contains($0.id) }.reduce(Int64(0)) { $0 + $1.sharedBytes }
            if shared >= 1 << 20 {
                note("Up to \(Format.bytes(shared)) is shared with copies elsewhere, so emptying the \(TrashWording.name) frees less.",
                     symbol: "link", tint: Palette.secondary)
            }
            note("Nothing is deleted. You can put everything back with Undo until you empty the \(TrashWording.name), and stop at any item.",
                 symbol: "arrow.uturn.backward.circle", tint: Palette.mint)
            HStack(spacing: Metrics.control) {
                Spacer()
                Button("Cancel") { model.pendingPlans = nil; dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(primaryTitle(check, running: !running.isEmpty)) { model.confirmUninstall() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(check?.startable.isEmpty ?? true)
            }
        }
        .sheetChrome(.wide) // M26 D1
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm Uninstall")
    }

    /// "Uninstall", or only the apps that can go now when some wait for the helper or are blocked.
    private func primaryTitle(_ check: UninstallPreflight?, running: Bool) -> String {
        let verb = running ? "Quit and Uninstall" : "Uninstall"
        guard let check, check.startable.count < check.apps.count, !check.startable.isEmpty else { return verb }
        return check.startable.count == 1 ? "\(verb) \(check.startable[0].plan.app.name)" : "\(verb) \(check.startable.count) Apps"
    }

    private func appList(_ check: UninstallPreflight?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            SectionCaption(plans.count == 1 ? "App" : "Apps").padding(.leading, Metrics.tight)
            VStack(spacing: 0) {
                ForEach(plans.prefix(6)) { plan in
                    HStack(spacing: Metrics.control) {
                        AppBundleIcon(url: plan.app.url, size: 24)
                        Text(plan.app.name).lineLimit(1)
                        Spacer()
                        routeBadge(check?.apps.first { $0.id == plan.id }, plan: plan)
                        Text(Format.bytes(plan.estimatedBytes))
                            .font(TypeScale.bodyEmphasis)
                            .monospacedDigit()
                            .frame(width: 76, alignment: .trailing)
                    }
                    .font(TypeScale.body)
                    .padding(.horizontal, Metrics.inner)
                    .frame(minHeight: 38)
                    .accessibilityElement(children: .combine)
                }
                if plans.count > 6 {
                    Text("and \(plans.count - 6) more apps").font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metrics.inner)
                        .padding(.vertical, Metrics.inset)
                }
            }
            .padding(.vertical, Metrics.tight)
            .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(plans.count == 1 ? "App" : "Apps")
    }

    /// One badge per app: what goes, or why it waits.
    @ViewBuilder private func routeBadge(_ app: UninstallPreflight.App?, plan: UninstallPlan) -> some View {
        if let app, app.needsHelper {
            Badge(text: "Needs the helper", tint: Palette.warning)
        } else if let app, app.blockedReason != nil {
            Badge(text: "Can't be moved", tint: Palette.warning)
        } else if let app, app.bundle.route == .helper {
            Badge(text: "via the helper", tint: Palette.mint)
        } else {
            Badge(text: plan.components.isEmpty ? "app only" : "app + \(Format.items(plan.components.count))")
        }
    }

    private func note(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(TypeScale.body)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Quitting, then moving item by item (M14): the bar, the item being moved, each finished item as it lands, and Stop,
/// which takes effect after the current item.
struct UninstallProgressView: View {
    let model: UninstallerModel
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                if model.step == .quitting {
                    WorkingHero(symbol: "power", tint: Palette.amber).transition(.blurFade)
                } else {
                    StatusDisc(symbol: model.stopRequested ? "pause" : "trash", tint: Palette.amber)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace)) // Stop: trash → pause
                        .transition(.blurFade)
                }
            }
            .frame(width: 128, height: 128)
            Text(title)
                .font(TypeScale.title)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 22) // tuned
            if model.step == .moving {
                GlassProgressBar(fraction: Double(model.actDone) / Double(max(model.actTotal, 1)), step: model.actDone)
                    .frame(width: 400)
                    .padding(.top, Metrics.header)
                    .accessibilityLabel("Progress")
                    .accessibilityValue("\(model.actDone) of \(model.actTotal)")
                HStack(spacing: Metrics.inset) {
                    RollingCount(total: model.actTotal) { model.actDone }
                        .foregroundStyle(Palette.secondary)
                    Text("· \((model.actCurrent as NSString).lastPathComponent)")
                        .foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(TypeScale.caption)
                .monospacedDigit()
                .frame(maxWidth: 400)
                .padding(.top, Metrics.control)
                .accessibilityElement(children: .combine)
                UninstallItemLog(results: model.itemResults, roots: model.roots)
                    .frame(width: 440, height: 168)
                    .padding(.top, Metrics.section)
                Button(model.stopRequested ? "Stopping…" : "Stop") { model.stopUninstall() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.stopRequested)
                    .accessibilityHint("Stops after the item being moved now. Everything already moved can be put back with Undo.")
                    .padding(.top, Metrics.header)
            } else {
                Text("Apps may ask you to save open documents first.")
                    .font(TypeScale.subtitle)
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, Metrics.compact)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(Metrics.stateInset)
        .animation(reduceMotion ? nil : Motion.screen, value: model.step)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.stopRequested)
    }

    private var title: String {
        if model.step == .quitting { return "Asking apps to quit…" }
        return model.stopRequested ? "Stopping after this item…" : "Moving to the \(TrashWording.name)…"
    }
}

/// Finished items, newest at the bottom, each with what happened to it.
struct UninstallItemLog: View {
    let results: [UninstallItemResult]
    let roots: Roots
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Metrics.pair) {
                    ForEach(results) { result in
                        LogRow(result: result).id(result.id).transition(.blurFade)
                    }
                }
                .padding(Metrics.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: results.count) { _, _ in
                guard let last = results.last?.id else { return }
                if reduceMotion { proxy.scrollTo(last, anchor: .bottom) } else { withAnimation(Motion.snappy) { proxy.scrollTo(last, anchor: .bottom) } }
            }
        }
        .background(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous).fill(Palette.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Items handled so far")
    }

}

/// One handled item; a moved item's checkmark bounces once as its row lands (M25), still under Reduce Motion.
private struct LogRow: View {
    let result: UninstallItemResult
    @State private var landed = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let look: (symbol: String, tint: Color, text: String) = switch result.outcome {
        case .moved(let bytes): ("checkmark.circle.fill", Palette.mint, Format.bytes(bytes))
        case .failed: ("exclamationmark.circle.fill", Palette.warning, "Failed")
        case .skipped: ("minus.circle", Palette.tertiary, "Skipped")
        }
        let moved = if case .moved = result.outcome { true } else { false }
        HStack(spacing: Metrics.compact) {
            Image(systemName: look.symbol).foregroundStyle(look.tint)
                .symbolEffect(.bounce, value: landed && moved && !reduceMotion)
                .accessibilityHidden(true)
            Text((result.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Text(result.appName).foregroundStyle(Palette.tertiary).lineLimit(1)
            Spacer(minLength: 8)
            Text(look.text).foregroundStyle(look.tint == Palette.tertiary ? Palette.tertiary : Palette.secondary).monospacedDigit()
        }
        .font(TypeScale.caption)
        .padding(.horizontal, Metrics.compact)
        .frame(minHeight: 24)
        .accessibilityElement(children: .combine)
        .onAppear { landed = true }
    }
}

struct QuitFailedView: View {
    let model: UninstallerModel
    let names: [String]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            StatusDisc(symbol: "exclamationmark", tint: Palette.warning)
            Text("\(names.joined(separator: ", ")) didn't quit")
                .font(TypeScale.display)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .shakeOnArrival()
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Metrics.stateTop)
            Text("Nothing was moved. Quit \(names.count == 1 ? "it" : "them") yourself (check for unsaved documents), then try again.")
                .font(TypeScale.subtitle)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)
                .padding(.top, Metrics.compact)
            Button("Back to Apps") { model.finish() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, Metrics.block)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(Metrics.stateInset)
    }
}
