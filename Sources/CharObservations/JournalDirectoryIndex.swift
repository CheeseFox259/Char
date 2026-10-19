import Foundation
import Darwin

/// Directory entries change independently of journal contents. Reuse entries while
/// each directory's identity/mtime/ctime is unchanged; append cursors still stat
/// every known journal on each poll. New nested directories are visited immediately.
final class JournalDirectoryIndex {
    private struct Revision: Equatable {
        let device: Int32
        let inode: UInt64
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int
    }
    private struct Directory {
        let url: URL
        let path: String
        init(_ url: URL) { self.url = url; self.path = url.path }
    }
    private struct Journal { let url: URL; let path: String }
    private struct Node {
        let directory: Directory
        let revision: Revision
        let directories: [Directory]
        let files: [Journal]
    }
    private let root: URL
    private let includes: (URL) -> Bool
    private var nodes: [String: Node] = [:]
    private let monitor = DirectoryChangeMonitor()
    private var cachedFiles: [URL] = []
    private(set) var fileListRevision: UInt64 = 0
    private var unmonitoredPaths = Set<String>()
    private var resolvedRoot: String?
    private var reconcileAfter: TimeInterval = 0
    init(root: URL, includes: @escaping (URL) -> Bool) {
        self.root = root; self.includes = includes
    }
    func files() -> [URL] {
        let directory = Directory(root.resolvingSymlinksInPath())
        let now = ProcessInfo.processInfo.systemUptime
        let hints = monitor.changes()
        let reconcile = hints == nil || now >= reconcileAfter
        var dirty = hints ?? Set<String>()
        if resolvedRoot != directory.path { dirty.formUnion(nodes.keys) }
        // The root is always checked: missing roots and symlink retargeting must
        // be discovered on the very next poll, including before a watcher exists.
        var changed = nodes[directory.path] == nil || resolvedRoot != directory.path || !dirty.isEmpty
        let checked = reconcile ? Set(nodes.keys) : unmonitoredPaths.union([directory.path])
        for path in checked {
            guard let node = nodes[path] else { continue }
            if revision(node.directory) != node.revision {
                dirty.insert(path); changed = true
            }
        }
        if reconcile { reconcileAfter = now + 5 }
        guard changed else { return cachedFiles }
        var visited = Set<String>()
        let result = visit(directory, dirty: dirty, visited: &visited)
        nodes = nodes.filter { visited.contains($0.key) }
        monitor.retain(visited)
        resolvedRoot = directory.path
        let next = result.sorted { $0.path < $1.path }.map(\.url)
        if next != cachedFiles { fileListRevision &+= 1; cachedFiles = next }
        unmonitoredPaths = Set(nodes.keys.filter { !monitor.contains($0) })
        return cachedFiles
    }
    private func visit(_ directory: Directory, dirty: Set<String>, visited: inout Set<String>) -> [Journal] {
        guard let revision = revision(directory) else { return [] }
        visited.insert(directory.path)
        let node: Node
        if let previous = nodes[directory.path], previous.revision == revision && !dirty.contains(directory.path) {
            node = previous
        } else {
            if nodes[directory.path]?.revision.inode != revision.inode || nodes[directory.path]?.revision.device != revision.device { monitor.remove(directory.path) }
            monitor.watch(directory.path) // Arm before enumeration; no write-to-watch gap.
            guard let entries = try? FileManager.default.contentsOfDirectory(at: directory.url, includingPropertiesForKeys: nil,
                                                                              options: [.skipsHiddenFiles]) else { return [] }
            var directories: [Directory] = [], files: [Journal] = []
            for entry in entries {
                var value = stat()
                let path = entry.path
                let result = path.withCString { lstat($0, &value) }
                guard result == 0 else { continue }
                if value.st_mode & S_IFMT == S_IFDIR { directories.append(Directory(entry)) }
                else if includes(entry) { files.append(Journal(url: entry, path: path)) }
            }
            node = Node(directory: directory, revision: revision, directories: directories, files: files)
            nodes[directory.path] = node
        }
        var files = node.files
        for child in node.directories { files.append(contentsOf: visit(child, dirty: dirty, visited: &visited)) }
        return files
    }
    private func revision(_ directory: Directory) -> Revision? {
        var value = stat()
        // Cache the path once. Foundation URL filesystem conversion can resolve
        // every component repeatedly on each unchanged-directory poll.
        let result = directory.path.withCString { stat($0, &value) }
        guard result == 0, value.st_mode & S_IFMT == S_IFDIR else { return nil }
        return Revision(device: value.st_dev, inode: UInt64(value.st_ino), modifiedSeconds: value.st_mtimespec.tv_sec,
                        modifiedNanos: value.st_mtimespec.tv_nsec, changedSeconds: value.st_ctimespec.tv_sec,
                        changedNanos: value.st_ctimespec.tv_nsec)
    }
}
