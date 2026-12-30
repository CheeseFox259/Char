import AppKit
import CharPlatform

struct PerformanceTarget: Identifiable, Sendable {
    let id: String
    let title: String
    let kind: String
    let processID: Int32?
    var imageCacheBytes: Int = 0
    var sharedImageCacheBytes: Int = 0
}
struct PerformanceRow: Identifiable {
    let target: PerformanceTarget
    let statistics: ProcessPerformanceStatistics
    var id: String { target.id }
}

@MainActor final class PerformanceMonitor: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var rows: [PerformanceRow] = []
    var targets: (() -> [PerformanceTarget])?
    private var statistics: [String: ProcessPerformanceStatistics] = [:]
    private var timer: Timer?
    private var sampling = false
    private var generation = 0
    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value; generation += 1
        timer?.invalidate(); timer = nil
        for id in statistics.keys { statistics[id]?.resetBaseline() }
        guard value else { return }
        tick()
        let timer = Timer(timeInterval: 1,repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer,forMode: .common); self.timer = timer
    }
    func reset() {
        generation += 1; statistics.removeAll(); rows = []
        if enabled { tick() }
    }
    private func tick() {
        guard enabled, !sampling, let targets else { return }
        let current = targets(), revision = generation
        sampling = true
        Task { [weak self] in
            let samples = await Task.detached(priority: .utility) {
                current.map { $0.processID.flatMap(ProcessPerformanceSample.read) }
            }.value
            guard let self else { return }
            self.sampling = false
            guard self.enabled, revision == self.generation else { return }
            let ids = Set(current.map(\.id))
            self.statistics = self.statistics.filter { ids.contains($0.key) }
            self.rows = zip(current,samples).map { target,sample in
                var value = self.statistics[target.id] ?? ProcessPerformanceStatistics()
                value.record(sample); self.statistics[target.id] = value
                return PerformanceRow(target: target,statistics: value)
            }
        }
    }
    deinit { timer?.invalidate() }
}

extension CompanionRuntime {
    func performanceTargets() -> [PerformanceTarget] {
        var targets = [PerformanceTarget(id: "host", title: "Char", kind: "host", processID: ProcessInfo.processInfo.processIdentifier)]
        let resolved = resolvedAppearance
        let activePackageIDs = resolved.activePackageIDs.isEmpty ? [PetSkinStore.defaultID] : resolved.activePackageIDs.sorted()
        let scriptOwnerID = resolved.behavior.script?.packageID
        let petOwnerID = resolved.pet.packageID

        for pkgID in activePackageIDs {
            let title = skinStore?.skins.first(where: { $0.id == pkgID })?.name ?? "Char"
            let pid = (pkgID == scriptOwnerID) ? appearanceScript?.processID : nil
            targets.append(PerformanceTarget(id: "skin/" + pkgID, title: title, kind: "appearance", processID: pid))
        }

        let processes = capabilityHost?.runningPluginProcesses ?? [:]
        for entry in pluginEntries.filter(\.enabled).sorted(by: { $0.plugin.name < $1.plugin.name }) {
            targets.append(PerformanceTarget(id: "plugin/" + entry.id, title: entry.plugin.name, kind: "adapter", processID: processes[entry.id]))
        }
        for index in targets.indices {
            let usage = interfaceImages.usage(owner: targets[index].id)
            targets[index].imageCacheBytes = usage.bytes
            targets[index].sharedImageCacheBytes = usage.shared
            if targets[index].kind == "host" {
                targets[index].imageCacheBytes = interfaceImages.bytes + (skinStore?.cachedImageBytes ?? 0) + (panel?.surface.pet.petArtworkCacheBytes ?? 0)
                targets[index].sharedImageCacheBytes = interfaceImages.sharedBytes + (skinStore?.sharedImageCacheBytes ?? 0)
            }
            if targets[index].kind == "appearance" {
                let pkgID = String(targets[index].id.dropFirst("skin/".count))
                let shape = skinStore?.imageCacheUsage(for: pkgID) ?? usage
                let compositeBytes = (pkgID == petOwnerID) ? (panel?.surface.pet.petArtworkCacheBytes ?? 0) : 0
                targets[index].imageCacheBytes = shape.bytes + compositeBytes
                targets[index].sharedImageCacheBytes = shape.shared
            }
        }
        return targets
    }
}
