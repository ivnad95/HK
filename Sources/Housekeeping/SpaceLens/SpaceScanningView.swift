import HousekeepingCore
import SwiftUI

/// Live progress. Stop asks first, then shows whatever was read so far.
struct SpaceScanningView: View {
    let model: SpaceLensModel
    @State private var confirmStop = false
    @State private var stopping = false
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            WorkingHero(symbol: ModuleStyle.of(.spaceLens).symbol, tint: LensColors.accent)
            Text(stopping ? "Stopping…" : "Mapping \(model.target.name)…")
                .font(TypeScale.title)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : Motion.snappy, value: stopping)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 30) // tuned
            ScanPathLabel(roots: model.roots, read: { model.currentPath }, maxWidth: 560)
                .padding(.top, Metrics.control)
            Sampled({ model.itemsVisited }) { found in
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let seconds = max(0.1, context.date.timeIntervalSince(model.scanStarted))
                    Badge(text: "\(found.formatted()) items · \(Int(Double(found) / seconds).formatted()) per second", value: Double(found))
                }
            }
            .padding(.top, Metrics.inner)
            Button("Stop") { confirmStop = true }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(stopping)
                .accessibilityLabel("Stop scan")
                .padding(.top, Metrics.stateTop)
            Spacer()
        }
        .padding(Metrics.stateInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
}

