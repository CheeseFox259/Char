import Darwin

/// Synchronous vnode hints avoid callback latency between a write and the next
/// poll. A small descriptor budget bounds kernel resources; unwatched paths
/// retain the normal per-poll stat check. This owns no thread or timer.
final class DirectoryChangeMonitor {
    private let pollEvents: (Int32, UnsafePointer<Darwin.kevent>?, Int32, UnsafeMutablePointer<Darwin.kevent>?, Int32, UnsafePointer<timespec>?) -> Int32 = kevent
    private let queue = kqueue()
    private var descriptors: [String: Int32] = [:]
    private var paths: [Int32: String] = [:]
    private let limit: Int
    init() {
        var limits = rlimit()
        limit = getrlimit(RLIMIT_NOFILE, &limits) == 0 ? min(64, Int(limits.rlim_cur / 8)) : 0
        if queue >= 0 { _ = fcntl(queue, F_SETFD, FD_CLOEXEC) }
    }
    deinit {
        for descriptor in descriptors.values { close(descriptor) }
        if queue >= 0 { close(queue) }
    }
    func contains(_ path: String) -> Bool { descriptors[path] != nil }
    func watch(_ path: String) {
        guard queue >= 0, descriptors[path] == nil, descriptors.count < limit else { return }
        let descriptor = path.withCString { open($0, O_EVTONLY | O_CLOEXEC) }
        guard descriptor >= 0 else { return }
        var event = kevent(ident: UInt(descriptor), filter: Int16(EVFILT_VNODE), flags: UInt16(EV_ADD | EV_CLEAR),
            fflags: UInt32(NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_REVOKE | NOTE_ATTRIB), data: 0, udata: nil)
        guard pollEvents(queue, &event, 1, nil, 0, nil) == 0 else { close(descriptor); return }
        descriptors[path] = descriptor; paths[descriptor] = path
    }
    func remove(_ path: String) {
        if let descriptor = descriptors.removeValue(forKey: path) { paths.removeValue(forKey: descriptor); close(descriptor) }
    }
    func retain(_ retained: Set<String>) {
        for path in Array(descriptors.keys) where !retained.contains(path) { remove(path) }
    }
    /// nil requests a complete reconciliation after an event-queue error.
    func changes() -> Set<String>? {
        guard queue >= 0 else { return nil }
        var changed = Set<String>()
        var events: [Darwin.kevent] = Array(repeating: Darwin.kevent(ident: 0, filter: 0, flags: 0, fflags: 0, data: 0, udata: nil), count: 64)
        var timeout = timespec(tv_sec: 0, tv_nsec: 0)
        while true {
            let count = pollEvents(queue, nil, 0, &events, Int32(events.count), &timeout)
            guard count >= 0 else { return nil }
            if count == 0 { return changed }
            for event in events.prefix(Int(count)) {
                guard event.flags & UInt16(EV_ERROR) == 0, let path = paths[Int32(event.ident)] else { return nil }
                changed.insert(path)
            }
        }
    }
}
