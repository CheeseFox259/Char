import AppKit
import Darwin
import CharPlatform
import CharCore

extension CompanionRuntime {
    /// Repeatable isolated workload; no real clients, permissions or installed icon writes.
    func runMemoryCheck() async throws {
        guard demo, let skinStore,
              let source = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_PACKAGE"],
              let destination = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_OUTPUT"] else {
            throw PetSkinError.invalid("memory check requires an isolated demo and output directory")
        }
        defer { appearanceScript?.stop(); try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let skin = try skinStore.importPackage(at: URL(fileURLWithPath: source))
        let size = min(88, max(36, Double(ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_SIZE"] ?? "48") ?? 48))
        let placement = PetPlacement(rawValue: ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_PLACEMENT"] ?? "desktop") ?? .desktop
        selectSkin(skin.id); setPetSize(size); setPlacement(placement)
        let start = memoryReading(ProcessInfo.processInfo.processIdentifier)
        let environment = ProcessInfo.processInfo.environment
        let warmup = max(0, Double(environment["CHAR_PERF_WARMUP"] ?? "2") ?? 2)
        let sampleCount = max(2, Int(environment["CHAR_PERF_SAMPLES"] ?? "8") ?? 8)
        let interval = max(0.1, Double(environment["CHAR_PERF_INTERVAL"] ?? "1") ?? 1)
        let phaseNames = (environment["CHAR_PERF_PHASES"] ?? "idle,settings,actions").split(separator: ",").map(String.init)
        var phases: [[String:Any]] = []
        for phase in phaseNames {
            if phase == "settings" { showSettings() }
            else { settingsWindow?.close() }
            let phaseEpoch = ProcessInfo.processInfo.systemUptime
            setPerformanceBadge(phase == "badge" ? 1 : nil)
            panel.surface.performanceFrame = phase == "badge" ? { [weak self] now in
                self?.setPerformanceBadge(CGFloat(abs(sin((now - phaseEpoch) * 2))))
            } : nil
            panel.surface.performancePointer = { [weak panel] now in
                guard let panel else { return .zero }
                let center = panel.surface.pet.frame.centerForPerformance
                guard phase == "gaze" else { return NSPoint(x: -500, y: -500) }
                let t = now - phaseEpoch
                return NSPoint(x: center.x + 72 * sin(t * 2), y: center.y + 72 * cos(t * 3))
            }
            try await Task.sleep(nanoseconds: UInt64(warmup * 1e9))
            PerformanceWork.reset()
            var samples = [memoryReading(ProcessInfo.processInfo.processIdentifier)]
            for index in 0..<sampleCount {
                if phase == "actions" {
                    panel.surface.appearanceFeedback(["press","return","curious","celebrate"][index % 4])
                }
                try await Task.sleep(nanoseconds: UInt64(interval * 1e9))
                var sample = memoryReading(ProcessInfo.processInfo.processIdentifier)
                if let pid = appearanceScript?.processID {
                    let helper = memoryReading(pid)
                    sample["script_footprint_mib"] = helper["footprint_mib"]
                    sample["script_cpu_seconds"] = helper["cpu_seconds"]
                }
                samples.append(sample)
            }
            let first = samples.first!, last = samples.last!
            guard samples.allSatisfy({ $0["footprint_mib"] != nil }),
                  let firstCPU = first["cpu_seconds"], let lastCPU = last["cpu_seconds"],
                  let firstTime = first["time"], let lastTime = last["time"], lastTime > firstTime else {
                throw PetSkinError.invalid("process usage sample unavailable")
            }
            let cpu = (lastCPU-firstCPU)/(lastTime-firstTime)*100
            phases.append(["phase":phase,"cpu_percent":cpu,"samples":samples,"work":PerformanceWork.snapshot,"image_cache_bytes":skinStore.cachedImageBytes+panel.surface.pet.petArtworkCacheBytes,
                "source_cache_bytes":skinStore.cachedImageBytes,"composite_cache_bytes":panel.surface.pet.petArtworkCacheBytes,
                "current_layer_texture_bytes":panel.surface.pet.petLayerTextureBytes,
                "footprint_average_mib":samples.reduce(0) { $0+$1["footprint_mib"]! }/Double(samples.count)])
        }
        let output = URL(fileURLWithPath: destination)
        try FileManager.default.createDirectory(at: output,withIntermediateDirectories:true)
        panel.surface.performancePointer = nil
        panel.surface.performanceFrame = nil; setPerformanceBadge(nil)
        let report: [String:Any] = ["conditions":"release / isolated demo / day / \(placement.rawValue) \(Int(size))pt / 30fps / 7 fixture work ends / synthetic pointer",
            "warmup_seconds":warmup,"sample_count":sampleCount,"interval_seconds":interval,
            "startup":start,"startup_stages":PerformanceWork.startupStages,"phases":phases,
            "renderedFrame":panel.surface.pet.artworkCGImage.map { ["width":$0.width,"height":$0.height,"bitsPerComponent":$0.bitsPerComponent,"bitsPerPixel":$0.bitsPerPixel,"bitmapInfo":Int($0.bitmapInfo.rawValue),"colorSpace":$0.colorSpace?.name as String? ?? "unknown"] as [String:Any] } ?? [:]]
        try JSONSerialization.data(withJSONObject: report,options:[.prettyPrinted,.sortedKeys])
            .write(to:output.appendingPathComponent("memory-check.json"))
        print("Memory workload completed: startup, idle, settings and actions")
    }
}

private extension NSRect {
    var centerForPerformance: NSPoint { NSPoint(x: midX, y: midY) }
}

private func memoryReading(_ pid: Int32) -> [String:Double] {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to:&info) {
        $0.withMemoryRebound(to:Optional<rusage_info_t>.self,capacity:1) { proc_pid_rusage(pid,RUSAGE_INFO_V4,$0) }
    }
    guard result == 0 else { return [:] }
    return ["footprint_mib":Double(info.ri_phys_footprint)/1048576,
        "lifetime_peak_mib":Double(info.ri_lifetime_max_phys_footprint)/1048576,
        "rss_mib":Double(info.ri_resident_size)/1048576,
        "cpu_seconds":ProcessPerformanceSample.cpuSeconds(userTicks: info.ri_user_time, systemTicks: info.ri_system_time),
        "time":ProcessInfo.processInfo.systemUptime]
}
