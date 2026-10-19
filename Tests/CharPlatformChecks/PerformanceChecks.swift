import Foundation
import Darwin
import CharPlatform

func performanceChecks() {
    func sample(_ time: Double,_ cpu: Double,_ rss: UInt64,_ start: UInt64 = 1) -> ProcessPerformanceSample {
        ProcessPerformanceSample(processID: 20,started: start,timestamp: time,cpuSeconds: cpu,residentBytes: rss,physicalFootprintBytes:rss*2)
    }
    var stats = ProcessPerformanceStatistics()
    stats.record(sample(1,2,100))
    assert(stats.cpuPercent == nil && stats.averageCPUPercent == nil && stats.residentBytes == 100)
    stats.record(sample(2,3,200)); assert(stats.cpuPercent == 100)
    stats.record(sample(5,3.3,300))
    assert(abs(stats.cpuPercent! - 10) < 0.00001)
    assert(abs(stats.averageCPUPercent! - 32.5) < 0.00001,"CPU mean must be duration-weighted")
    assert(stats.averageResidentBytes == 200 && stats.peakResidentBytes == 300 && stats.peakCPUPercent == 100)
    assert(stats.averagePhysicalFootprintBytes == 400 && stats.peakPhysicalFootprintBytes == 600)
    stats.record(nil); assert(stats.cpuPercent == nil && stats.residentBytes == nil && stats.physicalFootprintBytes == nil)
    stats.record(sample(100,10,400)); assert(stats.cpuPercent == nil && stats.measuredSeconds == 4,"missing process must break the interval")
    stats.record(sample(101,20,500,2)); assert(stats.cpuPercent == nil && stats.measuredSeconds == 4,"PID reuse must not combine CPU counters")
    stats.resetBaseline(); stats.record(sample(200,30,600,2)); assert(stats.cpuPercent == nil && stats.measuredSeconds == 4,"paused time excluded")
    let measuredFootprint = stats.averagePhysicalFootprintBytes
    stats.record(ProcessPerformanceSample(processID:20,started:2,timestamp:201,cpuSeconds:31,residentBytes:700))
    assert(stats.physicalFootprintBytes == nil && stats.averagePhysicalFootprintBytes == measuredFootprint,"unavailable footprint must not become zero")
    assert(ProcessPerformanceSample.read(-1) == nil)
    let native = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier)
    assert(native != nil && native!.physicalFootprintBytes != nil && native!.physicalFootprintBytes! > 0 && native!.residentBytes > 0 && native!.started > 0 && native!.cpuSeconds >= 0,"read actual own-process native usage")
    // Compare the public reader to an independent POSIX seconds counter. A
    // synthetic sample cannot catch treating Mach ticks as nanoseconds on ARM.
    let before = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier)!
    var usageBefore = rusage(); assert(getrusage(RUSAGE_SELF, &usageBefore) == 0)
    var digest: UInt64 = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 0.12
    while ProcessInfo.processInfo.systemUptime < deadline { digest = digest &* 31 &+ UInt64(clock()) }
    let after = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier)!
    var usageAfter = rusage(); assert(getrusage(RUSAGE_SELF, &usageAfter) == 0)
    func seconds(_ value: rusage) -> Double {
        Double(value.ru_utime.tv_sec + value.ru_stime.tv_sec) +
            Double(value.ru_utime.tv_usec + value.ru_stime.tv_usec) / 1e6
    }
    let reference = seconds(usageAfter) - seconds(usageBefore)
    assert(reference > 0.05 && abs(after.cpuSeconds-before.cpuSeconds-reference) < 0.02,
           "Native CPU accounting must agree with POSIX seconds; digest=\(digest)")
    print("Performance: weighted averages, gaps, pause, PID identity and native own-process read passed")
}
