import SwiftUI

/// M23 step 4 "one body": a Settings section in the app's own language instead of a grouped `Form`. A `SectionCaption`,
/// a glass card whose rows the call site splits with `SettingsHairline()`, and an optional footer under it.
struct SettingsCard<Content: View>: View {
    let title: String?
    let footer: String?
    let tint: Color?
    let interactive: Bool
    @ViewBuilder let content: Content

    init(_ title: String? = nil, footer: String? = nil, tint: Color? = nil, interactive: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.tint = tint
        self.interactive = interactive
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.compact) {
            if let title { SectionCaption(title).padding(.leading, Metrics.inset) }
            // Call sites put a `SettingsHairline()` between rows; the stack spacing keeps it 12 pt from each.
            VStack(alignment: .leading, spacing: Metrics.inner) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Metrics.inner)
                .padding(.horizontal, Metrics.section)
                .glassSurface(cornerRadius: Metrics.cardRadius, tint: tint, interactive: interactive)
            if let footer {
                Text(footer)
                    .font(TypeScale.caption).foregroundStyle(Palette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.inset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The line between two rows of a `SettingsCard`.
struct SettingsHairline: View {
    var body: some View {
        Rectangle().fill(Palette.stroke).frame(height: 1).accessibilityHidden(true)
    }
}

/// One settings row: title over an explanatory caption on the left, the control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Metrics.inner) {
            SettingsLabel(title: title, detail: detail)
            Spacer(minLength: Metrics.inner)
            control
        }
    }
}

extension SettingsRow where Control == EmptyView {
    init(_ title: String, detail: String? = nil) { self.init(title, detail: detail) { EmptyView() } }
}

/// A row whose control is the macOS switch. The switch keeps `title` as its accessibility label.
struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
                .accessibilityHint(detail ?? "") // the explanation, read on the switch itself
        }
    }
}

/// Title over caption, as on the left of every row.
struct SettingsLabel: View {
    let title: String
    var detail: String?
    /// The title names work in progress ("Checking…"): a light sweeps it while this is on (M25).
    var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.pair) {
            if working {
                Text(title).font(TypeScale.body).foregroundStyle(Palette.cream).workingText()
            } else {
                Text(title).font(TypeScale.body).foregroundStyle(Palette.cream)
            }
            if let detail, !detail.isEmpty {
                Text(detail).font(TypeScale.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Keep the selected section and its controls in the same window viewport.
struct SettingsPages<Content: View>: View {
    let pages: [String]
    @ViewBuilder let content: (String) -> Content
    @State private var selection: String?

    var body: some View {
        let current = selection ?? pages[0]
        VStack(spacing: Metrics.gap) {
            Picker("Settings section", selection: Binding(get: { current }, set: { selection = $0 })) {
                ForEach(pages, id: \.self) { page in Text(page).tag(page) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            content(current)
        }
    }
}
