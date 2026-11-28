#if HOUSEKEEPER_DEV
import AppKit
import SwiftUI

/// Development builds only (`HK_UPDATE_AUTOPILOT` under HK_ROOT): scrolls the Settings form so the Updates section is
/// in view for a screenshot. Inactive views do nothing.
struct ScreenshotReveal: NSViewRepresentable {
    let isActive: Bool

    func makeNSView(context: Context) -> NSView { RevealView(isActive: isActive) }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class RevealView: NSView {
    private let isActive: Bool

    init(isActive: Bool) {
        self.isActive = isActive
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard isActive, window != nil else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self else { return }
            self.scrollToVisible(self.bounds.insetBy(dx: 0, dy: -12))
        }
    }
}
#endif
