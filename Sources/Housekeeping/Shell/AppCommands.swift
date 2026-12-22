import AppKit
import HousekeepingCore
import SwiftUI

/// What the visible screen offers the menu bar (M26 D10, M22 KB-5..7): ⌘⌫ and ⌘Z act on whatever screen publishes
/// them with `.focusedSceneValue`. `enabled` is false when there's nothing to act on, so the item greys out.
struct ScreenCommand {
    let title: String
    var enabled = true
    let perform: @MainActor () -> Void
}

extension FocusedValues {
    /// ⌘⌫: moves the screen's selection to the Trash (through its own confirm sheet, as the button does).
    @Entry var trashCommand: ScreenCommand?
    /// ⌘Z: puts the last batch back, while the screen still offers it.
    @Entry var undoCommand: ScreenCommand?
}

/// The main window's menus: Go (⌘1–⌘7 for the seven modules in sidebar order, ⌃⌘S for the sidebar), Edit › Undo
/// Move to Trash (⌘Z) and File › Move to Trash (⌘⌫), the last two from the focused screen.
struct AppCommands: Commands {
    let model: AppModel
    @FocusedValue(\.trashCommand) private var trashCommand
    @FocusedValue(\.undoCommand) private var undoCommand

    /// Sidebar order: the sections, then their modules.
    static let modules = ModuleSection.allCases.flatMap(\.modules)

    var body: some Commands {
#if !APP_STORE
        CommandGroup(after: .appInfo) {
            Button("Get Housekeeper Pro…") {
                NotificationCenter.default.post(name: .openProComparison, object: nil)
            }
            Button("Check for Updates…") { model.releaseUpdates?.checkNow() }
                .disabled(model.releaseUpdates?.canCheckNow != true)
        }
#endif
        CommandMenu("Go") {
            Button(ShellDestination.home.title) { go(.home) }
            Button(ShellDestination.utilities.title) { go(.utilities) }
            Divider()
            ForEach(Array(Self.modules.enumerated()), id: \.element) { index, module in
                Button(ModuleStyle.of(module).title) { go(.module(module)) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Divider()
            Button("Command Palette…") {
                NotificationCenter.default.post(name: .openCommandPalette, object: nil)
            }
            .keyboardShortcut("k", modifiers: .command)
            Divider()
            Button(model.sidebarCollapsedByUser ? "Pin Dock Always Visible" : "Auto-Hide Dock") {
                model.setSidebarExpanded(model.sidebarCollapsedByUser)
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }
        CommandGroup(before: .undoRedo) {
            Button(undoCommand?.title ?? "Undo Move to \(TrashWording.name)") { undoCommand?.perform() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(undoCommand?.enabled != true)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(trashCommand?.title ?? "Move to \(TrashWording.name)") { trashCommand?.perform() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(trashCommand?.enabled != true)
        }
    }

    private func go(_ destination: ShellDestination) {
        // Repeated keyboard navigation must not wait for the pointer's transition.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if case let .module(module) = destination { model.seenModules.insert(module) }
            model.navigate(to: destination)
        }
    }
}

extension Notification.Name {
    static let openCommandPalette = Notification.Name("Housekeeper.openCommandPalette")
    static let openProComparison = Notification.Name("Housekeeper.openProComparison")
}
