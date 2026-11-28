import AppKit
import HousekeepingCore
import SwiftUI

/// What an app left behind after the user moved it to the Trash.
struct TrashOffer: Identifiable {
    let id = UUID()
    let appURL: URL
    let appName: String
    let bundleID: String?
    let components: [AppComponent]
    var totalSize: Int64 { components.reduce(0) { $0 + $1.allocatedSize } }
}

/// Settings › "Offer to remove leftovers when an app is moved to the Trash". Watches the Trash
/// while Housekeeper runs and shows a small panel. It never acts: "Review" opens the normal
/// review, and nothing moves until the user confirms there.
@MainActor @Observable
final class TrashOfferController {
    private(set) var state: TrashWatcher.State = .stopped
    private(set) var current: TrashOffer?
    @ObservationIgnored private weak var model: ApplicationsModel?
    @ObservationIgnored private var watcher: TrashWatcher?
    @ObservationIgnored private var panel: NSPanel?

    init(model: ApplicationsModel) { self.model = model }

    func apply(enabled: Bool) {
        guard let model else { return }
        if enabled {
            guard watcher == nil else { return }
            let watcher = TrashWatcher(folder: model.roots.home(".Trash")) { [weak self] urls in
                Task { @MainActor in self?.handle(urls) }
            }
            state = watcher.start()
            if state == .watching { self.watcher = watcher }
        } else {
            watcher?.stop()
            watcher = nil
            state = .stopped
        }
    }

    /// Apps Housekeeper moved itself (its own uninstall) are in the ledger and are skipped.
    func handle(_ trashed: [URL]) {
        guard let model else { return }
        let ownMoves = Set(model.trash.ledger.all.map(\.trashed))
        for url in trashed where !ownMoves.contains(url.path) {
            Task { await prepare(url) }
        }
    }

    func prepare(_ url: URL) async {
        guard let model else { return }
        let roots = model.roots
        let known = model.uninstaller.apps
        let offer: TrashOffer? = await runBlocking {
            var record = AppLister(roots: roots).readRecord(url, root: url.deletingLastPathComponent())
            // The Trash may be unreadable inside; fall back to what the last app list knew.
            if record.bundleID == nil, let previous = known.first(where: { $0.url.lastPathComponent == url.lastPathComponent }) {
                record = AppRecord(url: url, allowedRoot: url.deletingLastPathComponent(), name: previous.name,
                                   bundleID: previous.bundleID, bundleName: previous.bundleName,
                                   executableName: previous.executableName, signing: previous.signing)
            }
            let finder = ComponentFinder(roots: roots, runner: nil)
            let components = finder.measure(finder.discover(record)).filter { $0.url != nil && $0.match != .bundle }
            guard !components.isEmpty else { return nil }
            return TrashOffer(appURL: url, appName: record.name, bundleID: record.bundleID, components: components)
        }
        if let offer { present(offer) }
    }

    func present(_ offer: TrashOffer) {
        current = offer
        // Hosted outside the main window, so it gets the app's effective Reduce Motion here.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || (model?.host?.settings.reduceMotion ?? false)
        let view = TrashOfferView(offer: offer, onReview: { [weak self] in self?.review() },
                                  onDismiss: { [weak self] in self?.dismiss() })
            .preferredColorScheme(.dark)
            .environment(\.reduceMotionEffective, reduceMotion)
        let panel = panel ?? makePanel()
        panel.contentView = NSHostingView(rootView: view)
        panel.setContentSize(panel.contentView?.fittingSize ?? NSSize(width: 400, height: 170))
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        // The panel never becomes key, so VoiceOver isn't told it appeared (M22 VO-2).
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "\(offer.appName) left \(Format.items(offer.components.count)) behind",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func dismiss() {
        panel?.orderOut(nil)
        current = nil
    }

    func review() {
        guard let offer = current, let model else { return }
        dismiss()
        model.reviewLeftovers(TrashedAppLeftovers.result(appName: offer.appName, bundleID: offer.bundleID,
                                                         components: offer.components))
        NSApp.activate()
        NSApp.windows.first { $0 !== panel && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 170),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = "Leftovers"
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        return panel
    }
}

struct TrashOfferView: View {
    let offer: TrashOffer
    let onReview: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(alignment: .top, spacing: Metrics.gap) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: offer.appURL.path))
                    .resizable()
                    .frame(width: 46, height: 46)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .overlay(alignment: .bottomTrailing) {
                        // A small squircle tile on a solid base, so the app icon doesn't show through.
                        IconTile(symbol: "trash", accent: ModuleStyle.of(.applications).accent, size: 22, prominent: true)
                            .background(RoundedRectangle(cornerRadius: 22 * 0.29, style: .continuous).fill(Palette.backgroundTop))
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                            .offset(x: 6, y: 6)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.tight) {
                    Text("\(offer.appName) is in the Trash").font(TypeScale.headline).accessibilityAddTraits(.isHeader)
                    Text("It left \(Format.items(offer.components.count)) (\(Format.bytes(offer.totalSize))) in your Library. Review them before anything is moved.")
                        .font(TypeScale.body)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: Metrics.control) {
                Spacer()
                Button("Not Now", action: onDismiss)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Review Leftovers…", action: onReview)
                    .buttonStyle(OfferPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, Metrics.card)
        .padding(.top, Metrics.stateTop)
        .padding(.bottom, Metrics.header)
        .frame(width: 400)
        .background(GlassBackdrop(accent: ModuleStyle.of(.applications).accent,
                                  seed: ModuleID.allCases.firstIndex(of: .applications) ?? 0))
        .tint(Palette.amber)
        .foregroundStyle(Palette.cream)
    }
}

/// The panel is never key (it must not take focus from the app the user is in), and macOS draws tinted
/// glass desaturated in windows that aren't key, so `PrimaryButtonStyle` would look disabled here. This is
/// the same amber capsule as its frosted fallback, drawn without glass so it stays amber.
private struct OfferPrimaryButtonStyle: ButtonStyle {
    @Environment(\.reduceMotionEffective) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeScale.bodyStrong)
            .padding(.horizontal, Metrics.header)
            .padding(.vertical, 9)
            .foregroundStyle(Palette.backgroundTop)
            .background(Capsule().fill(LinearGradient(colors: [Palette.amber, Palette.amber.opacity(0.88)],
                                                      startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.06)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Palette.amber.opacity(0.35), radius: 10, y: 3)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : Motion.quick, value: configuration.isPressed)
            .contentShape(Capsule())
    }
}
