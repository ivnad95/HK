import AppKit
import HousekeepingCore
import SwiftUI

/// A luxury "What's New" presentation sheet shown when an update is available or clicked from notifications.
struct WhatsNewSheet: View {
    let release: ReleaseInfo
    let onDownload: () -> Void
    let onDismiss: () -> Void

    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: Metrics.inset) {
                ZStack {
                    Circle()
                        .fill(Palette.amber.opacity(0.2))
                        .frame(width: 72, height: 72)
                        .blur(radius: 16)
                    BrandMark(side: 48)
                }
                .padding(.top, Metrics.block)

                HStack(spacing: 8) {
                    Text("What's New in HouseKeeper")
                        .font(TypeScale.title)
                        .foregroundStyle(Palette.cream)
                    Text("v\(release.version)")
                        .font(TypeScale.captionStrong)
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.amber))
                }

                if let date = release.published {
                    Text("Published \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(TypeScale.caption)
                        .foregroundStyle(Palette.tertiary)
                }
            }

            // Release Notes Card
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Metrics.control) {
                    Text("Release Highlights")
                        .font(TypeScale.headline)
                        .foregroundStyle(Palette.secondary)
                        .padding(.bottom, 2)

                    ForEach(notesLines, id: \.self) { line in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "sparkle")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Palette.amber)
                                .padding(.top, 3)
                            Text(line)
                                .font(TypeScale.body)
                                .foregroundStyle(Palette.cream)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(Metrics.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(cornerRadius: Metrics.cardRadius)
                .padding(.horizontal, Metrics.page)
                .padding(.vertical, Metrics.pair)
            }
            .frame(maxHeight: 240)

            // Bottom Actions
            HStack(spacing: Metrics.control) {
                Button("Later") {
                    onDismiss()
                }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

                Button {
                    Haptic.beat()
                    onDownload()
                    onDismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("View release on GitHub")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Metrics.page)
            .padding(.top, Metrics.pair)
            .padding(.bottom, Metrics.block)
        }
        .frame(width: 520)
        .background(Palette.sheet)
        .preferredColorScheme(.dark)
    }

    private var notesLines: [String] {
        let lines = release.notes.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.isEmpty {
            return ["Performance improvements and minor fixes across all cleaner modules."]
        }
        return lines
    }
}
