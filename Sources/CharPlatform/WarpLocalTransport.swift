import Foundation
import Darwin

enum WarpLocalTransport {
    struct Instance: Decodable, Sendable {
        struct Endpoint: Decodable, Sendable { let host: String; let port: UInt16 }
        struct Broker: Decodable, Sendable { let socket_path: String }
        let protocol_version: Int; let instance_id: String; let pid: Int32
        let channel: String; let app_id: String
        let endpoint: Endpoint?; let credential_broker: Broker?
    }
    private static var directory: URL {
        let env = ProcessInfo.processInfo.environment
        if let path = env["WARP_LOCAL_CONTROL_DISCOVERY_DIR"] { return URL(fileURLWithPath: path) }
        if let path = env["XDG_RUNTIME_DIR"] { return URL(fileURLWithPath: path).appendingPathComponent("warp/local-control") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".warp/local-control")
    }
    private static func privateFile(_ path: String, type: mode_t) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_uid == getuid() &&
            info.st_mode & mode_t(S_IFMT) == type && info.st_mode & 0o077 == 0
    }
    static func instances(bundleID: String) -> [Instance] {
        guard privateFile(directory.path, type: mode_t(S_IFDIR)),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return files.prefix(64).compactMap { file in
            guard file.pathExtension == "json", privateFile(file.path, type: mode_t(S_IFREG)),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024,
                  let data = try? Data(contentsOf: file), let item = try? JSONDecoder().decode(Instance.self, from: data),
                  item.protocol_version == 1, item.app_id == bundleID, item.pid > 0,
                  item.channel == (bundleID == "dev.warp.WarpOss" ? "warp-oss" : "warp-stable"),
                  item.instance_id.count == 37, item.instance_id.hasPrefix("inst_"),
                  item.instance_id.dropFirst(5).allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  file.lastPathComponent == item.instance_id + ".json",
                  item.endpoint?.host == "127.0.0.1", item.endpoint?.port != 0,
                  item.credential_broker?.socket_path == item.instance_id + ".broker.sock",
                  kill(item.pid, 0) == 0 else { return nil }
            return item
        }
    }
    static func invoke(bundleID: String, arguments: [String], until: Date) async -> Data? {
        guard ["dev.warp.WarpOss", "dev.warp.Warp-Stable"].contains(bundleID), arguments.count >= 2 else { return nil }
        let action = arguments[0] + "." + arguments[1]
        guard ["pane.list", "window.focus", "pane.focus"].contains(action) else { return nil }
        var selectors: [String: String] = [:]
        var index = 2
        while index + 1 < arguments.count { selectors[arguments[index]] = arguments[index + 1]; index += 2 }
        let records = instances(bundleID: bundleID).filter { record in
            if let id = selectors["--instance"] { return record.instance_id == id }
            if let pid = selectors["--pid"] { return String(record.pid) == pid }
            return false
        }
        guard records.count == 1, let record = records.first, let endpoint = record.endpoint else { return nil }
        let credential = await Task.detached(priority: .utility) { broker(record, action: action, until: until) }.value
        guard let credential, Date() < until else { return nil }
        var target: [String: Any] = [:]
        for name in ["window", "tab", "pane"] {
            if let id = selectors["--" + name] { target[name] = ["type": "id", "id": id] }
        }
        let requestID = UUID().uuidString.lowercased()
        guard let body = try? JSONSerialization.data(withJSONObject: ["protocol_version": 1, "request_id": requestID, "target": target, "action": ["kind": action, "params": [:]]]),
              let url = URL(string: "http://127.0.0.1:\(endpoint.port)/v1/control") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: max(0.001, until.timeIntervalSinceNow))
        request.httpMethod = "POST"; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        guard let (data, response) = await WarpHTTPTransport.shared.send(request, until: until), Date() <= until,
              data.count <= 512 * 1024, response.statusCode == 200,
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["protocol_version"] as? Int == 1, envelope["request_id"] as? String == requestID,
              let result = envelope["response"] as? [String: Any], result["status"] as? String == "ok",
              let value = result["data"] else { return nil }
        return try? JSONSerialization.data(withJSONObject: value)
    }
    private static func wait(_ fd: Int32, events: Int16, until: Date) -> Bool {
        while Date() < until {
            var item = pollfd(fd: fd, events: events, revents: 0)
            let milliseconds = Int32(min(3000, max(1, ceil(until.timeIntervalSinceNow * 1000))))
            let result = Darwin.poll(&item, 1, milliseconds)
            if result < 0 && errno == EINTR { continue }
            return result > 0 && item.revents & (events | Int16(POLLHUP) | Int16(POLLERR)) != 0 && Date() <= until
        }
        return false
    }
    private static func broker(_ instance: Instance, action: String, until: Date) -> String? {
        let path = directory.appendingPathComponent(instance.instance_id + ".broker.sock").path
        guard privateFile(path, type: mode_t(S_IFSOCK)), Date() < until,
              let payload = try? JSONSerialization.data(withJSONObject: ["protocol_version": 1, "request_id": UUID().uuidString, "action": action]) else { return nil }
        let bytes = Array(path.utf8CString)
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return nil }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if connected != 0 {
            guard errno == EINPROGRESS || errno == EAGAIN,
                  wait(fd, events: Int16(POLLOUT), until: until) else { return nil }
            var failure: Int32 = 0; var failureSize = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &failureSize) == 0, failure == 0 else { return nil }
        }
        var peer: pid_t = 0; var peerSize = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &peer, &peerSize) == 0, peer == instance.pid else { return nil }
        var sent = 0
        while sent < payload.count, Date() < until {
            let count = payload.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!.advanced(by: sent), payload.count - sent) }
            if count < 0 && (errno == EAGAIN || errno == EINTR) { guard wait(fd, events: Int16(POLLOUT), until: until) else { return nil }; continue }
            guard count > 0 else { return nil }; sent += count
        }
        guard sent == payload.count, shutdown(fd, SHUT_WR) == 0 else { return nil }
        var response = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while Date() < until {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { guard wait(fd, events: Int16(POLLIN), until: until) else { return nil }; continue }
            guard count >= 0 else { return nil }
            if count == 0 { break }
            guard response.count + count <= 16 * 1024 else { return nil }
            response.append(contentsOf: buffer.prefix(count))
        }
        guard Date() <= until, let value = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
              let grant = value["grant"] as? [String: Any], grant["instance_id"] as? String == instance.instance_id,
              grant["action"] as? String == action, let token = value["bearer_token"] as? String,
              !token.isEmpty, token.count <= 4096, !token.contains("\r"), !token.contains("\n") else { return nil }
        return token
    }
}
