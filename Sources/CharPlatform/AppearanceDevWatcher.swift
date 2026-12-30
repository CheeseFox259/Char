import Foundation

public enum AppearanceDevWatchState: Equatable, Sendable {
    case inactive
    case active(directoryPath: String, packageID: String, reloadCount: Int, lastReloadAt: Date)
    case failed(directoryPath: String, message: String, failedAt: Date)
}

/// Watches a local `.charpet` creator directory for edits (manifest.json, PNGs, audio, scripts)
/// and triggers non-destructive validation + hot-import into `PetSkinStore` without requiring CLI builds.
@MainActor public final class AppearanceDevWatcher {
    public private(set) var state: AppearanceDevWatchState = .inactive
    public private(set) var watchedURL: URL?
    private var timer: Timer?
    private var lastFingerprint: String = ""
    private var reloadCount: Int = 0
    private let onUpdate: (Result<PetSkinManifest, Error>) -> Void

    public init(onUpdate: @escaping (Result<PetSkinManifest, Error>) -> Void) {
        self.onUpdate = onUpdate
    }

    public func startWatching(directory url: URL, interval: TimeInterval = 0.45) {
        stop()
        let standardized = url.standardizedFileURL
        watchedURL = standardized
        reloadCount = 0
        lastFingerprint = ""
        pollOnce(force: true)
        let clock = Timer(timeInterval: max(0.2, interval), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollOnce(force: false)
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    public func reloadNow() {
        pollOnce(force: true)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        watchedURL = nil
        lastFingerprint = ""
        reloadCount = 0
        state = .inactive
    }

    private func pollOnce(force: Bool) {
        guard let root = watchedURL else { return }
        let fp = Self.computeDirectoryFingerprint(at: root)
        guard force || fp != lastFingerprint else { return }
        lastFingerprint = fp
        do {
            let manifest = try PetSkinStore.validatePackage(at: root)
            reloadCount += 1
            state = .active(directoryPath: root.path, packageID: manifest.id, reloadCount: reloadCount, lastReloadAt: Date())
            onUpdate(.success(manifest))
        } catch {
            state = .failed(directoryPath: root.path, message: error.localizedDescription, failedAt: Date())
            onUpdate(.failure(error))
        }
    }

    private static func computeDirectoryFingerprint(at root: URL) -> String {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard fm.fileExists(atPath: root.path),
              let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else {
            return "missing"
        }
        var lines: [String] = []
        let prefixCount = root.path.count + 1
        for case let item as URL in enumerator {
            if item.lastPathComponent == ".DS_Store" { continue }
            guard let vals = try? item.resourceValues(forKeys: keys), vals.isRegularFile == true else { continue }
            let rel = String(item.standardizedFileURL.path.dropFirst(min(prefixCount, item.standardizedFileURL.path.count)))
            let mtime = vals.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = vals.fileSize ?? 0
            lines.append("\(rel)|\(size)|\(String(format: "%.4f", mtime))")
        }
        lines.sort()
        return lines.joined(separator: "\n")
    }
}
