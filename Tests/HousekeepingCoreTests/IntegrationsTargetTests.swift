import Foundation
import Testing
@testable import HousekeepingCore

/// Finder Services and Shortcuts hand over URLs; only folders and apps inside the roots get through.
@Suite("IntegrationsTargets")
struct IntegrationsTargetTests {
    func targets(_ fx: Fixture) -> IntegrationTargets { IntegrationTargets(roots: fx.roots) }

    // MARK: Folders

    @Test func acceptsAFolderAndRebasesItOntoTheRoot() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("~/Projects/Photos 2025")
        let result = targets(fx).folder(from: [folder])
        #expect(result == .success(URL(fileURLWithPath: folder.path, isDirectory: true)))
    }

    @Test func acceptsAnEmptyFolder() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let empty = try fx.dir("~/Empty")
        #expect(try targets(fx).folder(from: [empty]).get().path == empty.path)
    }

    @Test func acceptsAFolderItCannotRead() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let locked = try fx.dir("~/Locked")
        fx.lock(locked)
        // The scan reports "needs permission" later; the target itself is valid.
        #expect(try targets(fx).folder(from: [locked]).get().path == locked.path)
    }

    @Test func refusesAFolderBehindAFolderItCannotSearch() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let inner = try fx.dir("~/Private/Inner")
        fx.lock(inner.deletingLastPathComponent())
        #expect(targets(fx).folder(from: [inner]) == .failure(.permissionDenied(inner.path)))
    }

    @Test func refusesFilesAndPackages() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let file = try fx.file("~/Documents/report.pdf")
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let library = try fx.dir("~/Pictures/Photos Library.photoslibrary")
        for url in [file, app, library] {
            #expect(targets(fx).folder(from: [url]) == .failure(.notAFolder(url.path)))
        }
    }

    @Test func refusesNothingTooManyAndNonFileURLs() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let one = try fx.dir("~/One")
        let two = try fx.dir("~/Two")
        #expect(targets(fx).folder(from: []) == .failure(.nothingReceived))
        #expect(targets(fx).folder(from: [URL(string: "https://example.com/folder")!]) == .failure(.nothingReceived))
        #expect(targets(fx).folder(from: [one, two]) == .failure(.tooMany(2)))
    }

    @Test func refusesMissingPathsAndDanglingLinks() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let missing = fx.resolve("~/Gone")
        let dangling = try fx.symlink("~/Dangling", to: fx.resolve("~/Nowhere").path)
        #expect(targets(fx).folder(from: [missing]) == .failure(.missing(missing.path)))
        #expect(targets(fx).folder(from: [dangling]) == .failure(.missing(dangling.path)))
    }

    @Test func refusesFoldersOutsideTheDevelopmentRoot() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let other = try Fixture(); defer { other.remove() }
        let outside = try other.dir("~/Elsewhere")
        #expect(targets(fx).folder(from: [outside]) == .failure(.outsideDevelopmentRoot(outside.path)))
    }

    @Test func symlinkEscapeIsRefused() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let other = try Fixture(); defer { other.remove() }
        let outside = try other.dir("~/Secret")
        let link = try fx.symlink("~/Shortcut", to: outside.path)
        let parentLink = try fx.symlink("~/LinkedParent", to: other.home.path)
        #expect(targets(fx).folder(from: [link]) == .failure(.outsideDevelopmentRoot(link.path)))
        let throughParent = parentLink.appendingPathComponent("Secret")
        #expect(targets(fx).folder(from: [throughParent]) == .failure(.outsideDevelopmentRoot(throughParent.path)))
    }

    @Test func symlinkInsideTheRootResolvesToItsTarget() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let real = try fx.dir("~/Archive/2024")
        let link = try fx.symlink("~/Desktop/2024", to: real.path)
        #expect(try targets(fx).folder(from: [link]).get().path == real.path)
    }

    @Test func linkToAPackageIsStillAPackage() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let link = try fx.symlink("~/Desktop/Inkwell", to: app.path)
        #expect(targets(fx).folder(from: [link]) == .failure(.notAFolder(link.path)))
    }

    // MARK: Apps

    @Test func acceptsAppsTheUninstallerLists() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let top = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let nested = try fx.appBundle("/Applications/Utilities/Sketchpad.app", bundleID: "net.sketchpad.mac")
        let personal = try fx.appBundle("~/Applications/Tunebox.app", bundleID: "com.tunebox.player")
        let result = targets(fx).apps(from: [top, nested, personal, top])
        #expect(result.accepted.map(\.path) == [top.path, nested.path, personal.path])
        #expect(result.refused.isEmpty)
    }

    @Test func refusesAppsOutsideApplicationsFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let downloaded = try fx.appBundle("~/Downloads/Installer.app", bundleID: "com.example.installer")
        let deep = try fx.appBundle("/Applications/Vendor/Suite/Tool.app", bundleID: "com.vendor.tool")
        let helper = try fx.appBundle("/Applications/Inkwell.app/Contents/Library/LoginItems/Helper.app", bundleID: nil)
        let inner = try fx.appBundle("/Applications/Outer.app/Inner.app", bundleID: nil)
        let system = try fx.appBundle("/System/Applications/Calculator.app", bundleID: "com.apple.calculator")
        let result = targets(fx).apps(from: [downloaded, deep, helper, inner, system])
        #expect(result.accepted.isEmpty)
        #expect(result.refused == [downloaded, deep, helper, inner, system].map { .notInApplications($0.path) })
    }

    @Test func refusesSymlinkedAppsEvenWhenTheTargetIsAnApp() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let real = try fx.appBundle("/System/Cryptexes/App/System/Applications/Safari.app", bundleID: "com.apple.Safari")
        let link = try fx.symlink("/Applications/Safari.app", to: real.path)
        #expect(targets(fx).apps(from: [link]).refused == [.linkedApp(link.path)])
    }

    @Test func refusesNonApps() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let folder = try fx.dir("/Applications/Utilities")
        let fakeApp = try fx.file("/Applications/Notes.app", bytes: 10) // a file named like an app
        let document = try fx.file("/Applications/readme.txt", bytes: 10)
        let result = targets(fx).apps(from: [folder, fakeApp, document])
        #expect(result.accepted.isEmpty)
        #expect(result.refused == [.notAnApp(folder.path), .notAnApp(fakeApp.path), .notAnApp(document.path)])
    }

    @Test func mixedSelectionKeepsTheValidApps() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let good = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let missing = fx.resolve("/Applications/Gone.app")
        let result = targets(fx).apps(from: [missing, good])
        #expect(result.accepted.map(\.path) == [good.path])
        #expect(result.refused == [.missing(missing.path)])
    }

    @Test func refusesAppsOutsideTheDevelopmentRootAndBehindLockedFolders() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let other = try Fixture(); defer { other.remove() }
        let outside = try other.appBundle("/Applications/Elsewhere.app", bundleID: "com.example.elsewhere")
        let hidden = try fx.appBundle("/Applications/Vendor/Locked.app", bundleID: "com.vendor.locked")
        fx.lock(hidden.deletingLastPathComponent())
        let result = targets(fx).apps(from: [outside, hidden])
        #expect(result.refused == [.outsideDevelopmentRoot(outside.path), .permissionDenied(hidden.path)])
        #expect(targets(fx).apps(from: []).refused == [.nothingReceived])
    }

    @Test func parsingIsReadOnly() throws {
        let fx = try Fixture(); defer { fx.remove() }
        let app = try fx.appBundle("/Applications/Inkwell.app", bundleID: "com.inkwell.editor")
        let folder = try fx.dir("~/Documents")
        let before = try IntegrationsTargetTests.snapshot(fx.root)
        _ = targets(fx).apps(from: [app, folder])
        _ = targets(fx).folder(from: [folder])
        _ = targets(fx).folder(from: [app])
        #expect(try IntegrationsTargetTests.snapshot(fx.root) == before)
    }

    /// Every entry (folders and links too) with its type, size and modification time.
    static func snapshot(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let url = enumerator?.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: Set(keys))
            let kind = values.isSymbolicLink == true ? "link" : values.isDirectory == true ? "dir" : "file"
            result[url.path] = "\(kind)|\(values.fileSize ?? -1)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return result
    }
}
