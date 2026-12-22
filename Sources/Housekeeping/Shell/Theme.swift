import HousekeepingCore
import os
import SwiftUI

/// HouseKeeper Optical Glass 2.0 palette: landing-page smoked slate-teal gradient with vibrant teal, cyan,
/// and mint accents. Zero purple, zero orange, zero gold.
///
/// The module accents below stay inside that band: a warm tan or peach accent read as gold next to the teal, so
/// each module takes a different cool tone (bright cyan, green-teal, pale ice) instead.
enum Palette {
    static let backgroundTop = Color(hex: 0x112829)
    static let backgroundBottom = Color(hex: 0x091B1D)
    /// The window gradient's far corner and the menu-bar backdrop's middle.
    static let backgroundDeep = Color(hex: 0x0F1C1E)
    /// The darkest slate-teal: menu-bar backdrop foot and dense ink anchors.
    static let backgroundInk = Color(hex: 0x0A1415)
    /// Landing-page vibrant teal for highlights and companion surfaces.
    static let pool = Color(hex: 0x53E9D3)
    /// Primary action colour on controls: clean, rich teal.
    static let freeAction = Color(hex: 0x48E2CA)
    /// Sea-glass turquoise for contrast accents and App Manager highlights.
    static let vermilion = Color(hex: 0x38C9C0)
    static let scanHighlight = Color(hex: 0xE0FBF8)
    /// Landing-page cyan attention tone.
    static let amber = Color(hex: 0x5FC3D6)
    /// Semantic alias for the same cyan: `amber` is a legacy name for a cyan, and this alias lets new code say what
    /// it means. The old name stays, because files outside this palette still use it.
    static let accentCyan = Color(hex: 0x5FC3D6)
    static let peach = Color(hex: 0x7CE7FF)
    static let turquoise = Color(hex: 0x38C9C0)
    static let champagne = Color(hex: 0xF4EFE6)
    static let sunset = Color(hex: 0x4FD1A5)

    static let mint = Color(hex: 0x6CC4A1)
    static let cream = Color.white

    // Restrained per-workspace accents. They are edition-safe (no Pro prefix) so Free and Pro
    // share the same visual vocabulary: turquoise/mint for Home and Reclaim, lagoon blue for the
    // storage map, blue-violet for developer tools, glacier cyan for the timeline, and a
    // violet-teal blend for automation.
    static let lagoon = Color(hex: 0x3E9CC7)
    static let developer = Color(hex: 0x8C8EE6)
    static let glacier = Color(hex: 0x7CE7E8)
    static let automation = Color(hex: 0x7E8FE0)

    // Subtle smoked-teal aurora light matching the landing page app screenshots.
    static let auroraCoral = Color(hex: 0x2A7B78)
    static let auroraTeal = Color(hex: 0x206E6C)
    static let auroraWarm = Color(hex: 0x3A8D88)
    /// Opaque text colours keep nested panels from compounding label transparency.
    static let secondary = Color(hex: 0xE1EFEE)
    static let tertiary = Color(hex: 0xBCD3D2)
    static let panel = cream.opacity(0.065)
    static let panelStrong = cream.opacity(0.11)
    static let stroke = cream.opacity(0.28)
    static let hairline = cream.opacity(0.17)
    static let hover = cream.opacity(0.08)
    static let hoverStrong = cream.opacity(0.15)
    static var sheet: Color { backgroundBottom.opacity(GlassSupport.isLiquid ? 0.58 : 1) }
    static let warning = Color(hex: 0xF5B55D)
    static let critical = Color(hex: 0xF06B55)
    /// Live figures: consistent per-metric hues across Home, Resource Monitor, and Menu Bar.
    static let cpu = Color(hex: 0x5FC3D6)
    static let gpu = Color(hex: 0x53E9D3)
    static let battery = Color(hex: 0x6CC4A1)
    static let download = Color(hex: 0x53E9D3)
    static let upload = Color(hex: 0x7CE7FF)
    static let trash = Color(hex: 0x6CC4A1)
    /// Dark ink on vibrant teal fills (measured >= 6:1 AA).
    static let onAccent = Color(hex: 0x081515)

    static var background: LinearGradient {
        LinearGradient(colors: [backgroundTop, backgroundBottom], startPoint: .top, endPoint: .bottom)
    }
}

/// Per-workspace optical atmosphere: primary transmitted glow, secondary caustic bounce, and edge tint.
struct WorkspaceAtmosphere {
    let primary: Color
    let secondary: Color
    let edge: Color

    static let home = WorkspaceAtmosphere(primary: Palette.auroraCoral, secondary: Palette.auroraTeal, edge: Palette.peach)
    static let utilities = WorkspaceAtmosphere(primary: Palette.freeAction, secondary: Palette.turquoise, edge: Palette.champagne)
    static let history = WorkspaceAtmosphere(primary: Palette.mint, secondary: Palette.pool, edge: Palette.champagne)
    static let settings = WorkspaceAtmosphere(primary: Palette.turquoise, secondary: Palette.auroraTeal, edge: Palette.champagne)

    static let lagoon = WorkspaceAtmosphere(primary: Palette.lagoon, secondary: Palette.turquoise, edge: Palette.glacier)
    static let developer = WorkspaceAtmosphere(primary: Palette.developer, secondary: Palette.turquoise, edge: Palette.glacier)
    static let timeline = WorkspaceAtmosphere(primary: Palette.glacier, secondary: Palette.lagoon, edge: Palette.cream)
    static let automation = WorkspaceAtmosphere(primary: Palette.automation, secondary: Palette.turquoise, edge: Palette.mint)

    static func of(_ module: ModuleID) -> WorkspaceAtmosphere {
        switch module {
        case .smartCare: WorkspaceAtmosphere(primary: Palette.peach, secondary: Palette.turquoise, edge: Palette.freeAction)
        case .spaceLens: WorkspaceAtmosphere(primary: Palette.lagoon, secondary: Palette.turquoise, edge: Palette.glacier)
        case .cleanup: WorkspaceAtmosphere(primary: Palette.mint, secondary: Palette.turquoise, edge: Palette.freeAction)
        case .myClutter: WorkspaceAtmosphere(primary: Palette.peach, secondary: Palette.sunset, edge: Palette.champagne)
        case .performance: WorkspaceAtmosphere(primary: Palette.turquoise, secondary: Palette.freeAction, edge: Palette.peach)
        case .applications: WorkspaceAtmosphere(primary: Palette.vermilion, secondary: Palette.peach, edge: Palette.champagne)
        case .protection: WorkspaceAtmosphere(primary: Palette.mint, secondary: Palette.auroraTeal, edge: Palette.pool)
        }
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
            ModuleStyle(title: "System Overview", symbol: "sparkles", accent: Palette.amber,
                        claim: "One button checks everything you've enabled.",
                        features: [("checklist", "Runs your chosen modules together"),
                                   ("checkmark.shield", "Preselects only what's safe")],
                        isAvailable: true)
        case .cleanup:
            ModuleStyle(title: "Reclaim", symbol: "leaf", accent: Color(hex: 0x91C9B0),
                        claim: "Free space from junk that's safe to remove.",
                        features: [("archivebox", "Caches and logs that apps rebuild on their own"),
                                   ("paperclip", "Mail downloads and device backups to review"),
                                   ("hammer", "Build data and package caches from developer tools"),
                                   ("cpu", "Local AI models and AI app caches"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the \(TrashWording.name), with Undo")],
                        isAvailable: true)
        case .protection:
            ModuleStyle(title: "Privacy & Integrity", symbol: "shield.lefthalf.filled", accent: Color(hex: 0x8EB7AB),
                        claim: "Clear privacy traces and check which apps hold sensitive permissions.",
                        features: [("safari", "Browser history, cookies and recent items"),
                                   ("wifi", "Saved Wi-Fi networks, open and secure"),
                                   ("lock.shield", "Apps with Full Disk Access, Accessibility and more")],
                        isAvailable: true)
        case .performance:
            ModuleStyle(title: "Resource Monitor", symbol: "gauge.with.dots.needle.33percent", accent: Palette.peach,
                        claim: "Run maintenance and decide what starts with your Mac.",
                        features: [("wrench.and.screwdriver", "Maintenance tasks with clear explanations"),
                                   ("power", "Login and background items"),
                                   ("exclamationmark.shield", "Unsigned background items are flagged")],
                        isAvailable: true)
        case .applications:
            ModuleStyle(title: "App Manager", symbol: "square.grid.2x2", accent: Palette.sunset,
                        claim: "Uninstall apps completely and find what they left behind.",
                        features: [("trash.square", "Apps with all their support files"),
                                   ("arrow.down.app", "Available updates, linked to the source"),
                                   ("puzzlepiece.extension", "Leftovers of removed apps and old installers"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the \(TrashWording.name), with Undo")],
                        isAvailable: true)
        case .myClutter:
            ModuleStyle(title: "File Explorer", symbol: "doc.on.doc", accent: Palette.scanHighlight,
                        claim: "Find big, old, duplicate and similar files you forgot about.",
                        features: [("doc.badge.clock", "Large files, and when you last opened them"),
                                   ("square.on.square", "Exact duplicates, always keeping one copy"),
                                   ("photo.on.rectangle.angled", "Pictures that look nearly the same"),
                                   ("arrow.down.circle", "Downloads, by the site or app they came from")],
                        isAvailable: true)
        case .spaceLens:
            ModuleStyle(title: "Storage Atlas", symbol: "square.stack.3d.up", accent: Color(hex: 0x8ABDB3),
                        claim: "See what's taking space, folder by folder.",
                        features: [("map", "A map of any disk or folder"),
                                   ("list.bullet.indent", "Sorted list with sizes"),
                                   ("lock", "System folders shown, never selectable"),
                                   ("arrow.uturn.backward.circle", "Everything goes to the \(TrashWording.name), with Undo")],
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
             ("cpu", "AI models"), ("arrow.uturn.backward.circle", "Undo from the \(TrashWording.name)")]
        default:
            of(module).features
        }
    }
}

enum Format {
    /// One formatter (M26 P16): the class method allocated one per call, per row. Every caller is on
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
        post("Moved \(Format.items(outcome.moved.count)) to the \(TrashWording.name)"
             + (outcome.failures.isEmpty ? "" : ", \(outcome.failures.count) couldn't be moved"))
    }

    static func putBack(_ undo: UndoOutcome) {
        post("Put back \(Format.items(undo.restored.count))"
             + (undo.failures.isEmpty ? "" : ", \(undo.failures.count) couldn't be put back"))
    }
}
