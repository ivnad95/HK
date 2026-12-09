import HousekeepingCore
import SwiftUI

/// Left glass column: All actions, In the Trash, then one row per module that has history, as list rows with
/// count badges. The selection capsule glides between rows.
struct HistoryFilterColumn: View {
    @Bindable var model: HistoryModel
    @Environment(AppModel.self) private var app
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.pair) {
                    sectionTitle("Show")
                    row(.all, title: "All actions", symbol: "clock", tint: Palette.cream)
                    row(.inTrash, title: "In the \(TrashWording.name)", symbol: "arrow.uturn.backward.circle", tint: Palette.mint)
                    if !model.modules.isEmpty {
                        sectionTitle("Modules").padding(.top, Metrics.inner)
                        ForEach(model.modules) { module in
                            let style = ModuleStyle.of(module)
                            row(.module(module), title: style.title, symbol: style.symbol, tint: style.accent)
                        }
                    }
                }
                .padding(Metrics.control)
            }
            .scrollIndicators(.never)
            .m5ScrollFade() // a half-cut last row reads as clipped (M22 P2-14)
            VStack(alignment: .leading, spacing: Metrics.control) {
                Text("Nothing is deleted until you empty the \(TrashWording.name) in Finder.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Palette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { app.openTrash() } label: { Label("Open \(TrashWording.name)", systemImage: "trash") }
                    .buttonStyle(LensQuietButtonStyle())
            }
            .padding(Metrics.section)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .reviewPanel()
    }

    private func sectionTitle(_ text: String) -> some View {
        SectionCaption(text)
            .padding(.horizontal, Metrics.control)
            .padding(.bottom, Metrics.tight)
    }

    private func row(_ filter: HistoryModel.Filter, title: String, symbol: String, tint: Color) -> some View {
        FilterRow(title: title, symbol: symbol, tint: tint, count: model.count(filter),
                  selected: model.filter == filter, highlight: highlight) {
            Motion.perform(reduceMotion, Motion.snappy) { model.filter = filter }
        }
    }
}

/// One filter as a list row: its tile, title and count; the selected one sits in the gliding capsule.
private struct FilterRow: View {
    let title: String
    let symbol: String
    let tint: Color
    let count: Int
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ListRow(title: title, icon: .tile(symbol, tint), iconSize: 24, selected: selected, accent: tint,
                    minHeight: 38, selection: highlight) {
                EmptyView()
            } trailing: {
                Badge(text: "\(count)", tint: selected && tint != Palette.cream ? tint : Palette.cream)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count == 1 ? "1 action" : "\(count) actions")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
