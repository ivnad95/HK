import AppKit
import HousekeepingCore
import SwiftUI

/// One file (or package) in the My Clutter review, as a design v2 list row: quiet fills inside the glass column,
/// amber while selected (it goes), mint for the recommended keeper (it stays), the shared soft hover.
struct ClutterItemRow: View {
    enum Role: Equatable {
        case plain
        case member(ClutterSet.Kind)
        case keeper(ClutterSet.Kind)
    }

    @Environment(AppModel.self) private var appModel
    @Environment(\.reduceMotionEffective) private var reduceMotion
    let model: ClutterModel
    let flow: ModuleFlow
    let item: ScanItem
    var role: Role = .plain
    var thumbnail = false
    /// A narrow column: the keeper's tag shrinks to its seal.
    var compact = false

    var body: some View {
        let facet = model.facet(item)
        let selected = flow.isSelected(item)
        ListRow(title: item.title, subtitle: item.detail ?? Format.path(item.url.path, roots: model.roots),
                icon: thumbnail ? nil : .tile(symbol(facet), IconTile.neutral), iconSize: 26,
                minHeight: thumbnail ? 50 : Metrics.rowHeight, titleTruncation: .middle, titleSymbol: glyph(facet)) {
            HStack(spacing: Metrics.compact) {
                TriCheckbox(state: selected ? .all : .none, enabled: item.canTrash, label: item.title) {
                    model.toggle(item, flow: flow)
                }
                if thumbnail { ClutterThumbnail(path: item.url.path, size: 40) }
            }
        } trailing: {
            HStack(spacing: Metrics.control) {
                if case .keeper(let kind) = role { keepTag(kind) }
                // Size over date in one trailing column, so names keep the room.
                VStack(alignment: .trailing, spacing: Metrics.pair) {
                    Text(Format.bytes(facet?.isPlaceholder == true ? item.logicalSize : item.allocatedSize))
                        .font(TypeScale.rowDetail)
                        .foregroundStyle(selected ? Palette.cream : Palette.secondary)
                        .monospacedDigit()
                    let date = dateText(facet)
                    if !date.isEmpty {
                        Text(date).font(TypeScale.caption).foregroundStyle(Palette.tertiary).monospacedDigit()
                    }
                }
                .frame(minWidth: 80, alignment: .trailing)
            }
            .fixedSize() // the name truncates first; the tag, size and date never overlap
        }
        .background {
            RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(fill(selected: selected))
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: selected)
        .padding(.vertical, 1)
        .onTapGesture { model.toggle(item, flow: flow) }
        .contextMenu { menu }
        // One element: the name, then size, date, role and selection state; the checkbox is the action.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle) // clicking toggles; VoiceOver gets the same default action (M22 VO-4)
        .accessibilityAction { model.toggle(item, flow: flow) }
        .accessibilityLabel(item.title)
        .accessibilityValue(accessibilityValue(facet: facet, selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if item.canTrash { Button(selected ? "Deselect" : "Select") { model.toggle(item, flow: flow) } }
            Button("Reveal in Finder") { appModel.reveal(item.url) }
        }
    }

    private func accessibilityValue(facet: ClutterFacet?, selected: Bool) -> String {
        var parts = [Format.bytes(facet?.isPlaceholder == true ? item.logicalSize : item.allocatedSize)]
        let date = dateText(facet)
        if !date.isEmpty { parts.append(date) }
        switch role {
        case .keeper: parts.append("recommended to keep")
        case .member(.duplicates) where item.canTrash: if let reason = facet?.neverPreselected { parts.append(reason) }
        default: if facet?.isPlaceholder == true { parts.append("in iCloud, not downloaded") }
        }
        parts.append(item.canTrash ? (selected ? "selected" : "not selected") : "locked, list only")
        parts.append(item.detail ?? Format.path(item.url.path, roots: model.roots))
        return parts.joined(separator: ", ")
    }

    private var isKeeper: Bool { if case .keeper = role { true } else { false } }

    private func fill(selected: Bool) -> Color {
        if selected { return Palette.amber.opacity(0.08) }
        if isKeeper { return Palette.mint.opacity(0.08) }
        return .clear
    }

    /// "Keep · oldest" / "Keep · best" next to the size of the recommended keeper.
    @ViewBuilder private func keepTag(_ kind: ClutterSet.Kind) -> some View {
        Group {
            if compact {
                Image(systemName: "checkmark.seal.fill")
                    .font(TypeScale.body)
                    .foregroundStyle(Palette.mint)
                    .frame(width: 24, height: 22)
                    .background(Capsule().fill(Palette.mint.opacity(0.12)))
            } else {
                Chip(text: kind == .duplicates ? "Keep · oldest" : "Keep · best", symbol: "checkmark.seal.fill", tint: Palette.mint)
                    .fixedSize()
            }
        }
        .help(kind == .duplicates ? "The oldest copy. HouseKeeper recommends keeping it."
                                      : "The version with the most pixels. HouseKeeper recommends keeping it.")
            .accessibilityLabel("Recommended to keep")
    }

    /// A small glyph after the name: a copy you choose yourself (never preselected), or a file still in iCloud.
    private func glyph(_ facet: ClutterFacet?) -> (name: String, color: Color, label: String)? {
        switch role {
        case .keeper:
            return nil
        case .member(.duplicates) where item.canTrash && facet?.neverPreselected != nil:
            return ("hand.raised.fill", Palette.warning.opacity(0.85),
                    (facet?.neverPreselected ?? "") + ". Choose yourself whether to remove this copy.")
        default:
            return facet?.isPlaceholder == true
                ? ("icloud", Palette.secondary, "In iCloud, not downloaded. Never opened or checked.") : nil
        }
    }

    private func symbol(_ facet: ClutterFacet?) -> String {
        if item.isDirectory {
            return item.url.pathExtension.lowercased() == "app" ? "app" : (facet?.isPackage == true ? "shippingbox" : "folder")
        }
        return facet?.kind.symbol ?? "doc"
    }

    private func dateText(_ facet: ClutterFacet?) -> String {
        switch item.category {
        case let id where id.hasPrefix("large."):
            guard let date = facet?.lastAccess else { return "" }
            return "Opened " + RelativeDateText.named(date)
        case let id where id.hasPrefix("downloads."):
            return Format.date(item.lastUsed)
        case let id where id.hasPrefix("dupes."):
            return item.lastUsed.map { "Created " + Format.date($0) } ?? ""
        default:
            return Format.date(item.lastUsed)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Reveal in Finder") { appModel.reveal(item.url) }
        Divider()
        Button("Ignore This Item") {
            appModel.addIgnoreRule(IgnoreRule(module: .myClutter, target: .pathPrefix(item.url.path)))
        }
        Button("Ignore This Folder") {
            appModel.addIgnoreRule(IgnoreRule(module: .myClutter, target: .pathPrefix(item.url.deletingLastPathComponent().path)))
        }
    }
}

/// M26 P22: "3 hours ago" formatted once per date per minute, not on every row body (hover, selection and
/// scrolling re-run rows far more often than the text can change).
enum RelativeDateText {
    private static let style = Date.RelativeFormatStyle(presentation: .named)
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSString> = { // NSCache is thread-safe
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2_000
        return cache
    }()

    static func named(_ date: Date, now: Date = Date()) -> String {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60)
        let key = "\(minute)|\(date.timeIntervalSinceReferenceDate)" as NSString
        if let hit = cache.object(forKey: key) { return hit as String }
        let text = style.format(date)
        cache.setObject(text as NSString, forKey: key)
        return text
    }
}

/// A small read-only image thumbnail, loaded off the main thread, cached per pixel size, and
/// faded in once it's ready.
struct ClutterThumbnail: View {
    let path: String
    let size: CGFloat
    @State private var image: NSImage?
    @Environment(\.reduceMotionEffective) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size >= 36 ? 9 : 8, style: .continuous)
        ZStack {
            shape.fill(Palette.cream.opacity(0.08))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Image(systemName: "photo").foregroundStyle(Palette.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.cream.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
        .task(id: path) {
            let pixels = Int(size * 2)
            let key = "\(pixels)|\(path)" as NSString
            if let cached = ThumbnailCache.shared.object(forKey: key) {
                image = cached
                return
            }
            let path = path
            let loaded = await Task.detached(priority: .utility) { () -> CGImage? in
                ImageThumbnails.thumbnail(path: path, maxPixelSize: pixels)
            }.value
            guard let loaded else { return }
            let nsImage = NSImage(cgImage: loaded, size: NSSize(width: loaded.width, height: loaded.height))
            ThumbnailCache.shared.setObject(nsImage, forKey: key)
            Motion.perform(reduceMotion, Motion.quick) { image = nsImage }
        }
    }
}

@MainActor
enum ThumbnailCache {
    static let shared: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()
}
