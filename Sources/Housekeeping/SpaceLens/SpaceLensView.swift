import HousekeepingCore
import SwiftUI

/// Space Lens root: routes the phase to its screen and owns the review sheet.
struct SpaceLensView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.reduceMotionEffective) private var reduceMotion
    @Bindable var model: SpaceLensModel

    var body: some View {
        ZStack {
            switch model.phase {
            case .landing: SpaceLandingView(model: model).transition(.blurFade)
            case .scanning: SpaceScanningView(model: model).transition(.blurFade)
            case .map: SpaceMapScreen(model: model).transition(.blurFade)
            case .acting: SpaceActingView(model: model).transition(.blurFade)
            case .summary: SpaceSummaryView(model: model).transition(.blurFade)
            }
        }
        .animation(reduceMotion ? nil : Motion.screen, value: model.phase)
        .sheet(isPresented: $model.isReviewing) {
            SpaceReviewSheet(model: model)
        }
        .onAppear {
            // Sidebar badge: the size of what the last map holds (kept while a new scan runs).
            let host = app
            model.onTreeChange = { [weak host] tree in host?.moduleBadges[.spaceLens] = BadgeText.bytes(tree.root.size) }
        }
        .onChange(of: model.phase, initial: true) { _, phase in
            // Keep named destinations visible on the map. Action and summary screens still request extra space.
            if phase == .acting || phase == .summary {
                app.collapsedSidebarModules.insert(.spaceLens)
            } else {
                app.collapsedSidebarModules.remove(.spaceLens)
            }
        }
    }
}

/// Space Lens colours: folders in cool tones, files in pale ice, grouped items neutral.
enum LensColors {
    static let accent = Palette.lagoon
    static let folderHues: [Color] = [Color(hex: 0x5FC3D6), Color(hex: 0x7FD1B9), Color(hex: 0x7AA7E0),
                                      Color(hex: 0x4FB3A6), Color(hex: 0x93B7E6), Color(hex: 0x66CBB0)]
    /// Files are the pale ice tone: the folders keep the saturated mid-tones, so a file tile still reads as a
    /// leaf rather than a folder, without the warm gold the identity doesn't use.
    static let file = Palette.scanHighlight
    static let neutral = Palette.cream

    /// Protected tiles keep their colour (a lock badge marks them) so the map stays readable.
    static func fill(for node: SpaceNode, index: Int) -> Color {
        if node.status != .complete { return Palette.warning }
        switch node.kind {
        case .smallerFiles: return neutral
        case .file: return file
        case .directory: return folderHues[index % folderHues.count]
        }
    }

    static func symbol(for node: SpaceNode) -> String {
        switch node.kind {
        case .directory:
            if node.status == .unreadable { return "folder.badge.questionmark" }
            return node.name.hasSuffix(".app") ? "app" : "folder"
        case .file: return "doc"
        case .smallerFiles: return "square.stack.3d.up"
        }
    }
}

extension SpaceNode {
    /// "Smaller files" nodes show their count.
    var displayName: String {
        guard kind == .smallerFiles else { return name }
        return fileCount == 1 ? "1 small file" : "\(fileCount.formatted()) small files"
    }

    var kindLabel: String {
        switch kind {
        case .directory: "folder"
        case .file: "file"
        case .smallerFiles: "group of small files"
        }
    }
}
