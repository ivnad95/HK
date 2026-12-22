import AppKit
import HousekeepingCore
import SwiftUI

/// Read-only mapping workspace. All counters come from the live scanner; no invented percentage.
struct SpaceScanningView: View {
    let model: SpaceLensModel
    @State private var confirmStop = false
    @State private var stopping = false
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var appActive = NSApp.isActive

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Storage Atlas").font(TypeScale.page).accessibilityAddTraits(.isHeader)
                    Text("Explore what is using your storage.")
                        .font(TypeScale.lead).foregroundStyle(Palette.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 28) {
                        sculpture.frame(width: 280, height: 300)
                        scanDetails.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(spacing: 20) {
                        sculpture.frame(width: 240, height: 240)
                        scanDetails
                    }
                }
                .padding(24)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
                    shape.fill(Palette.backgroundInk)
                    if !opaque {
                        shape.fill(LinearGradient(colors: [Palette.pool.opacity(0.32), .clear, Palette.amber.opacity(0.16)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(Palette.cream.opacity(0.23), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                Label("Read-only scan. Nothing will be moved or deleted.", systemImage: "lock.shield")
                    .font(TypeScale.body).foregroundStyle(Palette.secondary)
            }
            .padding(24)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in appActive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in appActive = false }
        .confirmationDialog("Stop mapping?", isPresented: $confirmStop) {
            Button("Stop and Show Results") {
                stopping = true
                model.stopScan()
            }
            Button("Keep Scanning", role: .cancel) {}
        } message: {
            Text("You'll see everything found so far. Folders that weren't reached are marked, and can't be selected.")
        }
    }

    private var sculpture: some View {
        OpticalWaveScanner(
            symbol: "square.stack.3d.up.fill",
            tint: Palette.turquoise,
            side: 176
        )
    }

    private var scanDetails: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                WorkingSpinner(size: 16, tint: Palette.amber)
                Text(stopping ? "Stopping…" : "Mapping \(model.target.name)…")
                    .font(TypeScale.title).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Reading folder sizes and building your storage landscape.")
                .font(TypeScale.body).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Sampled({ model.itemsVisited }) { found in
                TimelineView(.animation(minimumInterval: 0.5, paused: !appActive)) { context in
                    let seconds = max(0.1, context.date.timeIntervalSince(model.scanStarted))
                    VStack(alignment: .leading, spacing: 13) {
                        metric("Items inspected", value: found.formatted(), icon: "folder")
                        metric("Items per second", value: Int(Double(found) / seconds).formatted(), icon: "speedometer")
                        metric("Elapsed", value: "\(Int(seconds)) s", icon: "clock")
                    }
                    .transaction { $0.animation = nil }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Current folder").font(TypeScale.caption).foregroundStyle(Palette.secondary)
                ScanPathLabel(roots: model.roots, read: { model.currentPath }, maxWidth: 420)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
            }
            ProgressView().progressViewStyle(.linear).tint(Palette.amber)
                .accessibilityLabel("Scan in progress")
            Button("Stop scan") { confirmStop = true }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(stopping)
        }
    }

    private func metric(_ label: String, value: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(Palette.amber).frame(width: 20)
            Text(label).font(TypeScale.body).foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            Text(value).font(TypeScale.title).monospacedDigit().foregroundStyle(Palette.cream)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ScanLandform: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: p(0.08, 0.36))
        path.addCurve(to: p(0.58, 0.08), control1: p(0.20, 0.02), control2: p(0.40, 0.02))
        path.addCurve(to: p(0.95, 0.54), control1: p(0.83, 0.06), control2: p(0.99, 0.30))
        path.addCurve(to: p(0.44, 0.92), control1: p(0.86, 0.89), control2: p(0.65, 0.98))
        path.addCurve(to: p(0.08, 0.36), control1: p(0.14, 0.92), control2: p(0.01, 0.67))
        path.closeSubpath()
        return path
    }
}
