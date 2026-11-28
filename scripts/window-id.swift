// Prints the CGWindowID of the largest (or smallest) on-screen window of a process.
// Usage: window-id <process-name | pid> [minWidth] [largest|smallest|panel|list]
//   largest / smallest  normal windows (layer 0): the main window, Settings
//   panel               the menu-bar window (MenuBarExtra): the largest window above the normal layer, any level,
//                       taller than the status item itself
//   list                prints every on-screen window of the process (id, layer, bounds), for debugging
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Housekeeper"
let minWidth = CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) ?? 0 : 0
let mode = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "largest"
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]]) ?? []
let pid = Int(owner)

struct Candidate {
    let id: Int
    let layer: Int
    let width: Double
    let height: Double
    var area: Double { width * height }
}

let mine = windows.filter { info in
        pid.map { (info[kCGWindowOwnerPID as String] as? Int) == $0 }
            ?? ((info[kCGWindowOwnerName as String] as? String) == owner)
    }
    .compactMap { info -> Candidate? in
        guard let id = info[kCGWindowNumber as String] as? Int,
              let bounds = info[kCGWindowBounds as String] as? [String: Double] else { return nil }
        return Candidate(id: id, layer: info[kCGWindowLayer as String] as? Int ?? 0,
                         width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
    }

switch mode {
case "list":
    for window in mine { print("\(window.id) layer=\(window.layer) \(Int(window.width))x\(Int(window.height))") }
case "panel":
    // The status item's own window sits in the menu bar (about 24–37 pt tall); the panel hangs below it.
    let panels = mine.filter { $0.layer > 0 && $0.height > 80 && $0.width >= max(minWidth, 120) }
    if let best = panels.max(by: { $0.area < $1.area }) { print(best.id) } else { exit(1) }
default:
    let normal = mine.filter { $0.layer == 0 && $0.width >= minWidth }
    let best = mode == "smallest" ? normal.min(by: { $0.area < $1.area }) : normal.max(by: { $0.area < $1.area })
    if let best { print(best.id) } else { exit(1) }
}
