import HousekeepingCore
import os
import SwiftUI

/// Housekeeper palette (SPEC §3): satin teal for Free, graphite and icy blue glass for Pro.
enum Palette {
    static let backgroundTop = Color(hex: 0x18383A)
    static let backgroundBottom = Color(hex: 0x204346)
    /// The window gradient's far corner and the menu-bar backdrop's middle (M26 D1: one source, no local hex).
    static let backgroundDeep = Color(hex: 0x0C2729)
    /// The darkest graphite: the menu-bar backdrop's foot and the base of its cards.
    static let backgroundInk = Color(hex: 0x081C1E)
    /// Sea-glass reflected light for the companion.
    static let pool = Color(hex: 0x437B79)
    static let freeAction = Color(hex: 0x17605E)
    static let scanHighlight = Color(hex: 0xDCEBFF)
    static let amber = Color(hex: 0x99BFFF)
    static let mint = Color(hex: 0x7FD1B9)
    static let cream = Color(hex: 0xF0F4FA)
    /// 0.76 and 0.65 pass WCAG AA (4.5:1) on the cards, hover fills and glows they sit on (M22 CT-1, CT-2); text inside
    /// a selected row steps up to `secondary`.
    static let secondary = cream.opacity(0.76)
    static let tertiary = cream.opacity(0.65)
    static let panel = cream.opacity(0.06)
    static let panelStrong = cream.opacity(0.10)
    static let stroke = cream.opacity(0.12)
    /// A hairline between sections of a card or sheet.
    static let hairline = cream.opacity(0.08)
    /// The wash under the pointer on a row, a capsule or a tile (M26 D1/D3: one pair for the nine there were).
    static let hover = cream.opacity(0.07)
    /// The same on a small target (a dismiss button) where 7 % wouldn't read.
    static let hoverStrong = cream.opacity(0.14)
    /// A sheet's backdrop: the system's glass tinted deep teal on macOS 26, solid deep teal before (M22 P2-2).
    static var sheet: Color { backgroundBottom.opacity(GlassSupport.isLiquid ? 0.55 : 1) }
    static let warning = Color(hex: 0xF2C14E)
    /// Something wrong or over a limit (M23: one source for the window and the menu-bar panel, M22 P2-19).
    static let critical = Color(hex: 0xEF7B6B)
    /// Live figures: the same hue for a thing wherever it is drawn.
    static let cpu = Color(hex: 0x6FB7E8)
    static let gpu = Color(hex: 0xC59CF0)
    static let battery = Color(hex: 0x8ED39B)
    static let download = Color(hex: 0x7AB8F5)
    static let upload = Color(hex: 0xD3A6F2)
    static let trash = Color(hex: 0x8FCFB0)
    /// Dark text on amber and mint fills.
    static let onAccent = Color(hex: 0x17181B)

    static var background: LinearGradient {
        LinearGradient(colors: [backgroundTop, backgroundBottom], startPoint: .top, endPoint: .bottom)
    }


}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Per-module presentation: label, icon, accent colour and landing copy.
struct ModuleStyle {
    let title: String
    let symbol: String
    let accent: Color
    let claim: String
    let features: [(symbol: String, text: String)]
    let isAvailable: Bool


    static func of(_ module: ModuleID) -> ModuleStyle {
        switch module {
        case .smartCare:
            ModuleStyle(title: "Smart Care", symbol: "sparkles", accent: Palette.amber,
                        claim: "One button checks everything you've enabled.",
                        features: [("checklist", "Runs your chosen modules together"),
                                   ("checkmark.shield", "Preselects only what's safe")],
                        isAvailable: true)
        case .cleanup:
            ModuleStyle(title: "Cleanup", symbol: "bubbles.and.sparkles", accent: Color(hex: 0x62E3B5),
                        claim: "Free space from junk that's safe to remove.",
                        features: [("archivebox", "Caches and logs that apps rebuild on their own"),
                                   ("paperclip", "Mail downloads and device backups to review"),
                                   ("hammer", "Build data and package caches from developer tools"),
                                   ("cpu", "Local AI models and AI app caches"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the Trash, with Undo")],
                        isAvailable: true)
        case .protection:
            ModuleStyle(title: "Protection", symbol: "hand.raised", accent: Color(hex: 0x88A4FF),
                        claim: "Clear privacy traces and check which apps hold sensitive permissions.",
                        features: [("safari", "Browser history, cookies and recent items"),
                                   ("wifi", "Saved Wi-Fi networks, open and secure"),
                                   ("lock.shield", "Apps with Full Disk Access, Accessibility and more")],
                        isAvailable: true)
        case .performance:
            ModuleStyle(title: "Performance", symbol: "gauge.with.dots.needle.33percent", accent: Color(hex: 0xFF96BB),
                        claim: "Run maintenance and decide what starts with your Mac.",
                        features: [("wrench.and.screwdriver", "Maintenance tasks with clear explanations"),
                                   ("power", "Login and background items"),
                                   ("exclamationmark.shield", "Unsigned background items are flagged")],
                        isAvailable: true)
        case .applications:
            ModuleStyle(title: "Applications", symbol: "square.grid.2x2", accent: Color(hex: 0xFFA88A),
                        claim: "Uninstall apps completely and find what they left behind.",
                        features: [("trash.square", "Apps with all their support files"),
                                   ("arrow.down.app", "Available updates, linked to the source"),
                                   ("puzzlepiece.extension", "Leftovers of removed apps and old installers"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the Trash, with Undo")],
                        isAvailable: true)
        case .myClutter:
            ModuleStyle(title: "My Clutter", symbol: "doc.on.doc", accent: Color(hex: 0xC7A0FF),
                        claim: "Find big, old, duplicate and similar files you forgot about.",
                        features: [("doc.badge.clock", "Large files, and when you last opened them"),
                                   ("square.on.square", "Exact duplicates, always keeping one copy"),
                                   ("photo.on.rectangle.angled", "Pictures that look nearly the same"),
                                   ("arrow.down.circle", "Downloads, by the site or app they came from")],
                        isAvailable: true)
        case .spaceLens:
            ModuleStyle(title: "Space Lens", symbol: "chart.pie", accent: Color(hex: 0x69DDF5),
                        claim: "See what's taking space, folder by folder.",
                        features: [("square.grid.3x3.square", "A map of any disk or folder"),
                                   ("list.bullet.indent", "Sorted list with sizes"),
                                   ("lock", "System folders shown, never selectable"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the Trash, with Undo")],
                        isAvailable: true)
        }
    }
}

extension ModuleStyle {
    /// Short feature pills for a landing page (design v2: less text). Modules without their own list show their
    /// features until phase 2 shortens them.
    static func pills(of module: ModuleID) -> [(symbol: String, text: String)] {
        switch module {
        case .cleanup:
            [("archivebox", "Caches & logs"), ("globe", "App caches"), ("hammer", "Developer junk"),
             ("cpu", "AI models"), ("arrow.uturn.backward.circle", "Undo from the Trash")]
        default:
            of(module).features
        }
    }
}

enum Format {
    /// One formatter (M26 P16): the class method allocated one per call, per sphere and per row. Every caller is on
    /// the main thread (one, `SmartCareScanningView.valueText`, isn't statically isolated), so an unfair lock keeps
    /// it safe for a few nanoseconds instead of an actor hop.
    private static let byteFormatter = OSAllocatedUnfairLock(uncheckedState: {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }())

    static func bytes(_ value: Int64) -> String {
        byteFormatter.withLock { $0.string(fromByteCount: value) }
    }

    static func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) items" }

    static func date(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Path with the home folder shown as ~.
    static func path(_ path: String, roots: Roots) -> String {
        let home = roots.home.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// VoiceOver hears nothing when a screen swaps under its focus; these say what just finished (M22 VO-1).
@MainActor enum Announce {
    static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    static func scanned(_ result: ModuleResult) {
        let found = result.allItems.isEmpty ? "nothing found" : "\(Format.bytes(result.totalSize)) found"
        post(result.isPartial ? "Results ready, still measuring: \(found)" : "Scan finished, \(found)")
    }

    static func moved(_ outcome: TrashOutcome) {
        post("Moved \(Format.items(outcome.moved.count)) to the Trash"
             + (outcome.failures.isEmpty ? "" : ", \(outcome.failures.count) couldn't be moved"))
    }

    static func putBack(_ undo: UndoOutcome) {
        post("Put back \(Format.items(undo.restored.count))"
             + (undo.failures.isEmpty ? "" : ", \(undo.failures.count) couldn't be put back"))
    }
}
