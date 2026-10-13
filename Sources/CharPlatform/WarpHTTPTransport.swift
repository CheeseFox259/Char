import Foundation

final class WarpHTTPTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = WarpHTTPTransport()
    private struct Pending {
        let continuation: CheckedContinuation<(Data, HTTPURLResponse)?, Never>
        let task: URLSessionDataTask
        let timer: DispatchSourceTimer
        var response: HTTPURLResponse?
        var data = Data()
    }
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var session: URLSession!
    private override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]; config.httpShouldSetCookies = false; config.urlCache = nil
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }
    func send(_ request: URLRequest, until: Date) async -> (Data, HTTPURLResponse)? {
        guard Date() < until else { return nil }
        return await withCheckedContinuation { continuation in
            let task = session.dataTask(with: request)
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + max(0, until.timeIntervalSinceNow))
            timer.setEventHandler { [weak self] in self?.finish(task.taskIdentifier, failed: true) }
            lock.lock()
            pending[task.taskIdentifier] = Pending(continuation: continuation, task: task, timer: timer)
            lock.unlock()
            timer.resume(); task.resume()
        }
    }
    private func finish(_ id: Int, failed: Bool) {
        lock.lock(); let item = pending.removeValue(forKey: id); lock.unlock()
        guard let item else { return }
        item.timer.cancel()
        if failed { item.task.cancel() }
        let result = !failed ? item.response.map { (item.data, $0) } : nil
        item.continuation.resume(returning: result)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.expectedContentLength <= 512 * 1024 else {
            completionHandler(.cancel); finish(dataTask.taskIdentifier, failed: true); return
        }
        lock.lock()
        if var item = pending[dataTask.taskIdentifier] { item.response = response; pending[dataTask.taskIdentifier] = item }
        let exists = pending[dataTask.taskIdentifier] != nil
        lock.unlock()
        completionHandler(exists ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard var item = pending[dataTask.taskIdentifier] else { lock.unlock(); return }
        guard item.data.count + data.count <= 512 * 1024 else {
            lock.unlock(); finish(dataTask.taskIdentifier, failed: true); return
        }
        item.data.append(data); pending[dataTask.taskIdentifier] = item
        lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task.taskIdentifier, failed: error != nil)
    }
}
