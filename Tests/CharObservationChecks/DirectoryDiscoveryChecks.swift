import Foundation
import CharCore
import CharObservations

func testIncrementalNestedJournalDiscovery() throws {
    try inTemporaryDirectory { root in
        let claude = root.appendingPathComponent("claude")
        let codex = root.appendingPathComponent("codex")
        let poller = LocalObservationPoller(claudeProjectsRoot: claude, codexSessionsRoot: codex)
        poller.start() // Neither root exists yet.
        func stopped(_ id: String, at seconds: Int) -> String {
            "{\"type\":\"assistant\",\"sessionId\":\"\(id)\",\"timestamp\":\"2026-10-03T12:00:\(String(format: "%02d", seconds)).000Z\",\"message\":{\"stop_reason\":\"end_turn\"}}\n"
        }
        let nested = claude.appendingPathComponent("project/中文 café %/fresh.jsonl")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try append(stopped("fresh", at: 1), to: nested)
        try check(poller.poll().first?.key.nativeID == "fresh", "new root/nested journal missed by next poll")
        let builds = poller.fileListBuildCount
        try check(poller.poll().isEmpty, "cached directory replayed journal")
        try check(poller.fileListBuildCount == builds, "unchanged journal list was rebuilt")
        try append(stopped("resumed-old", at: 2), to: nested)
        try check(poller.poll().first?.key.nativeID == "resumed-old", "cached list delayed an old journal resuming")
        try check(poller.fileListBuildCount == builds, "append rebuilt an unchanged file list")
        let sibling = nested.deletingLastPathComponent().appendingPathComponent("sibling.jsonl")
        try append(stopped("sibling", at: 2), to: sibling)
        try check(poller.poll().first?.key.nativeID == "sibling", "new journal in cached directory missed")
        let renamed = claude.appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: claude.appendingPathComponent("project"), to: renamed)
        try append(stopped("after-rename", at: 3), to: renamed.appendingPathComponent("中文 café %/later.jsonl"))
        try check(poller.poll().contains { $0.key.nativeID == "after-rename" }, "renamed directory's new journal missed")
        try FileManager.default.removeItem(at: claude)
        try check(poller.poll().isEmpty, "deleted root emitted phantom events")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try append(stopped("recreated", at: 4), to: claude.appendingPathComponent("new.jsonl"))
        try check(poller.poll().first?.key.nativeID == "recreated", "recreated root missed")
        // More directories than the bounded vnode budget: both watched and
        // fallback paths must still discover a new file on the very next poll.
        for index in 0..<160 {
            let file = claude.appendingPathComponent("many/\(index)/first.jsonl")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try append(stopped("many-\(index)", at: 7), to: file)
        }
        try check(poller.poll().count == 160, "bounded watcher discovery dropped directories")
        for index in [0, 40, 80, 159] {
            try append(stopped("later-\(index)", at: 8), to: claude.appendingPathComponent("many/\(index)/later.jsonl"))
        }
        try check(Set(poller.poll().map { $0.key.nativeID }) == Set(["later-0", "later-40", "later-80", "later-159"]),
                  "watched or fallback directory delayed discovery")
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: claude)
        let throughAlias = LocalObservationPoller(claudeProjectsRoot: alias, codexSessionsRoot: codex)
        throughAlias.start()
        try append(stopped("alias-new", at: 5), to: claude.appendingPathComponent("alias-new.jsonl"))
        try check(throughAlias.poll().first?.key.nativeID == "alias-new", "symlinked root stopped discovering journals")
        let replacement = root.appendingPathComponent("new-target")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: replacement)
        try append(stopped("alias-retargeted", at: 6), to: replacement.appendingPathComponent("new.jsonl"))
        try check(throughAlias.poll().first?.key.nativeID == "alias-retargeted", "replaced symlink target was not checked immediately")
    }
}
