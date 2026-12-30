import Foundation

public struct PackageArchiveError: Error, Equatable, CustomStringConvertible, Sendable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var description: String { reason }
}

/// Shared safe directory and ZIP archive staging for `.charintegration`, `.charpet`, and `.charpreset` packages.
/// Validates ZIP central directory headers before extracting any bytes and verifies extracted entries against symlinks and traversal.
public enum PackageArchiveIO {
    public static func withPreparedRoot<T>(
        at source: URL,
        maxBytes: Int,
        maxEntries: Int,
        markerFile: String,
        body: (URL) throws -> T
    ) throws -> T {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard fm.fileExists(atPath: source.path) else {
            throw PackageArchiveError("package path does not exist: \(source.lastPathComponent)")
        }
        let values = try source.resourceValues(forKeys: keys)
        guard values.isSymbolicLink != true else {
            throw PackageArchiveError("symbolic links are not allowed")
        }

        if values.isDirectory == true {
            return try body(source)
        }

        guard values.isRegularFile == true, source.pathExtension.lowercased() == "zip" else {
            throw PackageArchiveError("package must be a directory or .zip archive")
        }
        let compressedBytes = values.fileSize ?? 0
        guard compressedBytes > 0, compressedBytes <= maxBytes else {
            throw PackageArchiveError("archive size exceeds limit (\(maxBytes / (1024 * 1024)) MiB)")
        }

        try preflightZipArchive(at: source, maxBytes: maxBytes, maxEntries: maxEntries)

        let staging = fm.temporaryDirectory.appendingPathComponent("char-archive-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try runCommand("/usr/bin/ditto", ["-x", "-k", source.path, staging.path])
        let macosxMeta = staging.appendingPathComponent("__MACOSX")
        if fm.fileExists(atPath: macosxMeta.path) {
            try? fm.removeItem(at: macosxMeta)
        }

        try verifyExtractedTree(at: staging, maxBytes: maxBytes, maxEntries: maxEntries)

        if fm.fileExists(atPath: staging.appendingPathComponent(markerFile).path) {
            return try body(staging)
        }
        let children = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: Array(keys))
            .filter { $0.lastPathComponent != ".DS_Store" }
        if children.count == 1,
           (try? children[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           fm.fileExists(atPath: children[0].appendingPathComponent(markerFile).path) {
            return try body(children[0])
        }
        throw PackageArchiveError("archive is missing required \(markerFile)")
    }

    public static func createZip(from directory: URL, to destinationZip: URL) throws {
        let fm = FileManager.default
        let parent = destinationZip.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tempZip = parent.appendingPathComponent(".export-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZip) }
        try runCommand("/usr/bin/ditto", ["-c", "-k", "--keepParent", "--norsrc", directory.path, tempZip.path])
        if fm.fileExists(atPath: destinationZip.path) {
            _ = try fm.replaceItemAt(destinationZip, withItemAt: tempZip)
        } else {
            try fm.moveItem(at: tempZip, to: destinationZip)
        }
    }

    private static func preflightZipArchive(at url: URL, maxBytes: Int, maxEntries: Int) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw PackageArchiveError("corrupt ZIP archive") }

        func u16(_ offset: Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt64 {
            UInt64(bytes[offset])
                | (UInt64(bytes[offset + 1]) << 8)
                | (UInt64(bytes[offset + 2]) << 16)
                | (UInt64(bytes[offset + 3]) << 24)
        }

        let minSearch = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        for i in stride(from: bytes.count - 22, through: minSearch, by: -1) {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard let eocd = eocdOffset else {
            throw PackageArchiveError("unsupported or corrupt ZIP central directory")
        }
        let totalEntries = u16(eocd + 10)
        let cdSize = Int(u32(eocd + 12))
        let cdOffset = Int(u32(eocd + 16))
        guard totalEntries > 0, totalEntries <= maxEntries else {
            throw PackageArchiveError("ZIP entry count out of bounds (1...\(maxEntries))")
        }
        guard cdOffset >= 0, cdSize > 0, cdOffset + cdSize <= eocd else {
            throw PackageArchiveError("corrupt ZIP central directory bounds")
        }

        var cursor = cdOffset
        var totalUncompressed: UInt64 = 0
        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdOffset + cdSize,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4b,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else {
                throw PackageArchiveError("corrupt ZIP central directory entry")
            }
            let uncompressed = u32(cursor + 24)
            guard uncompressed != 0xFFFF_FFFF else {
                throw PackageArchiveError("ZIP64 archives are not supported")
            }
            totalUncompressed += uncompressed
            guard totalUncompressed <= UInt64(maxBytes) else {
                throw PackageArchiveError("uncompressed ZIP size exceeds \(maxBytes / (1024 * 1024)) MiB")
            }
            let nameLen = u16(cursor + 28)
            let extraLen = u16(cursor + 30)
            let commentLen = u16(cursor + 32)
            let externalAttrs = u32(cursor + 38)
            let unixMode = (externalAttrs >> 16) & 0o170000
            if unixMode == 0o120000 {
                throw PackageArchiveError("ZIP archive contains symbolic links")
            }
            if unixMode != 0, unixMode != 0o100000, unixMode != 0o040000 {
                throw PackageArchiveError("ZIP archive contains unsupported special file types")
            }
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= cdOffset + cdSize,
                  let name = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) else {
                throw PackageArchiveError("ZIP entry path must be valid UTF-8")
            }
            guard isSafeArchiveEntryPath(name) else {
                throw PackageArchiveError("unsafe path in ZIP archive: \(name)")
            }
            cursor = nameEnd + extraLen + commentLen
        }
    }

    public static func isSafeArchiveEntryPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard !trimmed.isEmpty else { return false }
        return trimmed.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    private static func verifyExtractedTree(at root: URL, maxBytes: Int, maxEntries: Int) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else {
            throw PackageArchiveError("unreadable extracted archive")
        }
        var totalBytes = 0
        var entries = 0
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        for case let item as URL in enumerator {
            entries += 1
            guard entries <= maxEntries else { throw PackageArchiveError("extracted archive has too many entries") }
            let values = try item.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true,
                  values.isDirectory == true || values.isRegularFile == true else {
                throw PackageArchiveError("extracted archive contains links or special files")
            }
            let resolved = item.standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(rootPath + "/") else {
                throw PackageArchiveError("extracted entry escaped staging directory")
            }
            totalBytes += values.fileSize ?? 0
            guard totalBytes <= maxBytes else {
                throw PackageArchiveError("extracted archive exceeds size limit")
            }
        }
    }

    private static func runCommand(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw PackageArchiveError("archive tool failed: \(detail.prefix(300))")
        }
    }
}
