import HousekeepingCore
import SwiftUI

/// Landing pages: why Full Disk Access matters, with the deep link and "Check Again".
/// Kept to two lines of text so every landing page still fits a default-size window.
struct OnboardingAccessCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let access = model.access
        HStack(alignment: .center, spacing: Metrics.gap) {
            IconTile(symbol: "lock.shield", accent: Palette.warning, size: 38)
            VStack(alignment: .leading, spacing: Metrics.pair) {
                Text("Allow Full Disk Access for complete scans")
                    .font(TypeScale.subtitle.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(access.stillOffAfterCheck
                     ? "Still off. If you just turned it on, quit and reopen HouseKeeper."
                     : "macOS keeps Mail, Safari, the \(TrashWording.name) and some app data private until you allow it. Scans still run, and places they can't read are marked.")
                    .font(TypeScale.body)
                    .foregroundStyle(access.stillOffAfterCheck ? Palette.warning : Palette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : Motion.snappy, value: access.stillOffAfterCheck)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Metrics.compact) {
                Button("Open System Settings") { model.openFullDiskAccessSettings() }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Privacy & Security › Full Disk Access: turn on HouseKeeper, or add it with +")
                    .accessibilityHint("Turn on HouseKeeper in the list, or add it with the plus button")
                CheckAgainButton(access: access).buttonStyle(SecondaryButtonStyle())
            }
            .fixedSize()
            OnboardingDismissButton(label: "Dismiss the Full Disk Access reminder") {
                Motion.perform(reduceMotion) { access.dismiss() }
            }
        }
        .padding(.leading, Metrics.gap)
        .padding(.trailing, Metrics.inner)
        .padding(.vertical, 11)
        .frame(maxWidth: 940)
        .glassSurface(cornerRadius: 20, tint: Palette.warning.opacity(0.08)) // tuned
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full Disk Access")
    }
}

/// Every other screen: one slim line with the same actions.
struct OnboardingAccessBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let access = model.access
        HStack(spacing: Metrics.compact) {
            Image(systemName: "lock.shield").accessibilityHidden(true)
            Text(access.stillOffAfterCheck
                 ? "Full Disk Access is still off. Reopen HouseKeeper if you just allowed it."
                 : "Full Disk Access is off, so some places can't be scanned.")
                .foregroundStyle(Palette.cream) // cream passes on the tinted glass; the icons keep the tint (M22 CT-5)
                .lineLimit(1)
                .truncationMode(.tail)
            Button("Allow…") { model.openFullDiskAccessSettings() }
                .buttonStyle(LinkButtonStyle(ink: Palette.amber))
                .fontWeight(.semibold)
                .help("Open Privacy & Security › Full Disk Access in System Settings")
                .accessibilityLabel("Allow Full Disk Access")
            Button { access.check(userInitiated: true) } label: {
                ZStack {
                    if access.isChecking {
                        WorkingSpinner(size: 12, tint: Palette.warning)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(access.isChecking)
            .help("Check Again")
            .accessibilityLabel(access.isChecking ? "Checking" : "Check Again")
            Button { Motion.perform(reduceMotion) { access.dismiss() } } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.tertiary)
            .help("Hide this reminder. Full Disk Access stays in Settings › General.")
            .accessibilityLabel("Dismiss the Full Disk Access reminder")
        }
        .font(TypeScale.caption)
        .foregroundStyle(Palette.warning)
        .padding(.horizontal, Metrics.inner) // no vertical padding: the 24 pt buttons set the height
        .glassCapsule(tint: Palette.warning.opacity(0.16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full Disk Access")
    }
}

/// "Check Again" that shows the check running (M25): a spinner and "Checking…" for at least 400 ms
/// (`AccessOnboarding.minimumVisibleCheck`). The caller sets the button style.
struct CheckAgainButton: View {
    let access: AccessOnboarding

    var body: some View {
        Button { access.check(userInitiated: true) } label: {
            if access.isChecking {
                WorkingLabel("Checking…")
            } else {
                Text("Check Again")
            }
        }
        .disabled(access.isChecking)
        .accessibilityLabel(access.isChecking ? "Checking" : "Check Again")
    }
}

/// Shown for a few seconds after access turns on while the app is open.
struct OnboardingGrantedNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Metrics.compact) {
            Image(systemName: "checkmark.shield").accessibilityHidden(true)
            Text("Full Disk Access is on. Scan again to include protected places.")
                .lineLimit(1)
            Button { model.access.hideGrantedNote() } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
            }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.tertiary)
                .accessibilityLabel("Dismiss")
        }
        .font(TypeScale.caption)
        .foregroundStyle(Palette.mint)
        .padding(.horizontal, Metrics.inner) // no vertical padding: the 24 pt button sets the height
        .glassCapsule(tint: Palette.mint.opacity(0.16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full Disk Access")
    }
}

/// A small round close control (quiet fill; it sits on glass).
struct OnboardingDismissButton: View {
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(TypeScale.fine.weight(.bold))
                .foregroundStyle(hovering ? Palette.cream : Palette.tertiary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Palette.hover))
                .pressable(in: Circle(), onHover: { hovering = $0 }) // M26 D3: the wash doubles it under the pointer
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
