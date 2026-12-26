import Foundation
import SwiftData

/// Copies the database files aside the first time a new build opens them, before SwiftData changes their format.
/// The two newest copies are kept.
enum StoreGuard {
    private static let lastBuildKey = "storeGuardBuild"

    static func copyBeforeUpdate() {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        guard UserDefaults.standard.string(forKey: lastBuildKey) != build else { return }
        let files = FileManager.default
        let store = ModelConfiguration().url
        guard files.fileExists(atPath: store.path) else {
            UserDefaults.standard.set(build, forKey: lastBuildKey)
            return
        }
        let library = files.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let root = library.appendingPathComponent("StoreBackups", isDirectory: true)
        let folder = root.appendingPathComponent(build, isDirectory: true)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: store.path + suffix)
            let target = folder.appendingPathComponent(source.lastPathComponent)
            guard files.fileExists(atPath: source.path), !files.fileExists(atPath: target.path) else { continue }
            try? files.copyItem(at: source, to: target)
        }
        let copies = ((try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .sorted { (Int($0.lastPathComponent) ?? 0) > (Int($1.lastPathComponent) ?? 0) }
        for old in copies.dropFirst(2) { try? files.removeItem(at: old) }
        UserDefaults.standard.set(build, forKey: lastBuildKey)
    }
}
