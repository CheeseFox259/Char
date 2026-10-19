import Foundation
import CharPlatform
import Darwin

/// Opt-in aggregate counters. Never logs pointer positions or session contents.
@MainActor enum PerformanceWork {
    static let enabled = ProcessInfo.processInfo.environment["CHAR_PERFORMANCE_WORK"] == "1"
    private static var counts: [String: Int] = [:]
    private static var stages: [[String: Any]] = []
    static func count(_ name: String, by amount: Int = 1) {
        guard enabled else { return }; counts[name, default: 0] += amount
    }
    static func reset() { counts.removeAll(keepingCapacity: true) }
    static var snapshot: [String: Int] { counts }
    static func stage(_ name: String) {
        guard enabled, let sample = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier) else { return }
        var row: [String: Any] = ["stage": name, "uptime": sample.timestamp, "rss_bytes": sample.residentBytes]
        if let bytes = sample.physicalFootprintBytes { row["physical_bytes"] = bytes }
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: Optional<rusage_info_t>.self, capacity: 1) { proc_pid_rusage(ProcessInfo.processInfo.processIdentifier, RUSAGE_INFO_V4, $0) }
        }
        if result == 0 { row["lifetime_peak_bytes"] = info.ri_lifetime_max_phys_footprint }
        stages.append(row)
    }
    static var startupStages: [[String: Any]] { stages }
}
