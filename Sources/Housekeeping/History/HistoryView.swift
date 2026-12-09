import AppKit
import HousekeepingCore
import SwiftUI

/// History of every action (SPEC §2.9): totals at the top, a filter column and a day-by-day
/// timeline with Put Back for moves that are still in the Trash.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let screen = model.historyScreen {
            HistoryScreen(model: screen)
        }
    }
}

private struct HistoryScreen: View {
    @Bindable var model: HistoryModel
    @Environment(AppModel.self) private var app
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        ZStack {
            if model.isEmpty {
                ModuleEmptyState(symbol: "clock.arrow.circlepath", tint: Palette.mint, title: "No actions yet", count: "0 actions",
                                 message: "Everything HouseKeeper moves to the \(TrashWording.name), puts back or runs shows up here, "
                                     + "with the date, the number of items and their size.",
                                 surface: .backdrop)
                    .transition(.blurFade)
            } else {
                content.transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.isEmpty)
        .onAppear { model.refresh() }
        // The Trash may have been emptied in Finder meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Motion.perform(reduceMotion) { model.refresh() }
        }
        // A move or Put Back elsewhere (menu bar, a module finishing) rewrites the watched ledger (M22 D10).
        .onChange(of: app.diskSpace.snapshot) { Motion.perform(reduceMotion) { model.refresh() } }
        .sheet(item: $model.pendingPutBack) { pending in
            PutBackSheet(model: model, pending: pending)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HistoryHeader(model: model)
            HStack(alignment: .top, spacing: Metrics.inner) {
                HistoryFilterColumn(model: model).frame(width: 260)
                HistoryTimelineView(model: model)
            }
            .padding(.horizontal, Metrics.inner)
            .padding(.bottom, Metrics.inner)
        }
    }
}
