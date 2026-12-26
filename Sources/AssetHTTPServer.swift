import Foundation
import Network

/// 本地只读 HTTP 服务：把 App 包内的 www 目录通过 http://127.0.0.1:<端口> 提供给 WKWebView。
///
/// 为什么不用 loadFileURL：iOS 的 WKWebView 对 file:// 页面禁用 localStorage / IndexedDB，
/// 记账、小票照片、汇率选择这些依赖 Web 存储的功能会失效。
/// 换成固定端口的本地 HTTP 后 origin 稳定（http://127.0.0.1:47823），Web 存储可长期
/// 保存在 App 自己的沙盒里（除非卸载 App 或手动清除）。
final class AssetHTTPServer {
    /// 固定端口候选（固定端口 = 固定 origin，本地数据才不会因为换端口而"丢失"）
    static let ports: [UInt16] = [47823, 47824, 47825]

    private let root: URL
    private let queue = DispatchQueue(label: "com.tripbook.russia2027.http")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    init(root: URL) {
        self.root = root
    }

    /// 依次尝试固定端口，返回最终监听到的端口（全部失败时也返回第一个，页面会加载失败但不崩溃）
    func start() -> UInt16 {
        for candidate in AssetHTTPServer.ports {
            if let bound = listen(on: candidate) {
                port = bound
                return bound
            }
        }
        port = AssetHTTPServer.ports[0]
        return port
    }

    private func listen(on candidate: UInt16) -> UInt16? {
        guard let nwPort = NWEndpoint.Port(rawValue: candidate) else { return nil }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: nwPort)

        guard let l = try? NWListener(using: params) else { return nil }
        let sem = DispatchSemaphore(value: 0)
        var bound: UInt16 = 0
        var failed = false

        l.stateUpdateHandler = { state in
            switch state {
            case .ready:
                bound = l.port?.rawValue ?? candidate
                sem.signal()
            case .failed, .cancelled:
                failed = true
                sem.signal()
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        l.start(queue: queue)

        _ = sem.wait(timeout: .now() + 3)
        if failed || bound == 0 {
            l.cancel()
            return nil
        }
        listener = l
        return bound
    }

    // MARK: - 连接处理

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                conn.cancel()
                return
            }
            var buf = buffer
            if let data = data { buf.append(data) }
            if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf.subdata(in: 0 ..< range.lowerBound), as: UTF8.self)
                self.respond(conn, requestHead: head)
            } else if error != nil || isComplete || buf.count > 64 * 1024 {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    private func respond(_ conn: NWConnection, requestHead: String) {
        let lines = requestHead
            .split(separator: "\r\n", omittingEmptySubsequences: true)
            .map(String.init)
        let first = lines.first ?? ""
        let parts = first.split(separator: " ").map(String.init)
        let method = parts.count > 0 ? parts[0] : "GET"
        var target = parts.count > 1 ? parts[1] : "/"

        if let q = target.firstIndex(of: "?") { target = String(target[..<q]) }
        if let h = target.firstIndex(of: "#") { target = String(target[..<h]) }
        if target == "/" { target = "/index.html" }
        let decoded = target.removingPercentEncoding ?? target
        let comps = decoded.split(separator: "/").map(String.init)
        if comps.contains("..") {
            sendRaw(conn, statusLine: "HTTP/1.1 403 Forbidden",
                    headers: ["Content-Type": "text/plain; charset=utf-8", "Content-Length": "9", "Connection": "close"],
                    body: Data("forbidden".utf8), head: method == "HEAD")
            return
        }
        guard let data = resourceData(relativePath: comps.joined(separator: "/")) else {
            sendRaw(conn, statusLine: "HTTP/1.1 404 Not Found",
                    headers: ["Content-Type": "text/plain; charset=utf-8", "Content-Length": "9", "Connection": "close"],
                    body: Data("not found".utf8), head: method == "HEAD")
            return
        }

        let total = data.count
        var rangeHeader: String?
        for line in lines.dropFirst() where line.lowercased().hasPrefix("range:") {
            rangeHeader = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        }
        let mime = AssetHTTPServer.mime(for: (comps.last ?? "").lowercased())
        var headers: [String: String] = [
            "Content-Type": mime,
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-cache",
            "Connection": "close"
        ]

        if let rh = rangeHeader, rh.lowercased().hasPrefix("bytes=") {
            let spec = rh.dropFirst(6)
            let pair = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var start = 0
            var end = total - 1
            if pair.count == 2 {
                if let s = Int(pair[0]), s >= 0 {
                    start = s
                    if let e = Int(pair[1]), e >= s { end = min(e, total - 1) }
                } else if let suffix = Int(pair[1]), suffix > 0 {
                    start = max(0, total - suffix)
                }
            }
            if start >= total || start > end {
                var h = headers
                h["Content-Range"] = "bytes */\(total)"
                h["Content-Length"] = "0"
                sendRaw(conn, statusLine: "HTTP/1.1 416 Range Not Satisfiable", headers: h, body: Data(), head: method == "HEAD")
                return
            }
            let slice = data.subdata(in: start ..< (end + 1))
            headers["Content-Range"] = "bytes \(start)-\(end)/\(total)"
            headers["Content-Length"] = "\(slice.count)"
            sendRaw(conn, statusLine: "HTTP/1.1 206 Partial Content", headers: headers, body: slice, head: method == "HEAD")
        } else {
            headers["Content-Length"] = "\(total)"
            sendRaw(conn, statusLine: "HTTP/1.1 200 OK", headers: headers, body: data, head: method == "HEAD")
        }
    }

    private func resourceData(relativePath: String) -> Data? {
        guard !relativePath.isEmpty else { return nil }
        let fileURL = root.appendingPathComponent(relativePath)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        return try? Data(contentsOf: fileURL, options: .mappedIfSafe)
    }

    private func sendRaw(_ conn: NWConnection, statusLine: String, headers: [String: String], body: Data, head: Bool) {
        var text = statusLine + "\r\n"
        for (k, v) in headers { text += k + ": " + v + "\r\n" }
        text += "\r\n"
        var payload = Data(text.utf8)
        if !head { payload.append(body) }
        conn.send(content: payload, isComplete: true, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static func mime(for filename: String) -> String {
        let ext: String
        if let dot = filename.lastIndex(of: ".") {
            ext = String(filename[filename.index(after: dot)...])
        } else {
            ext = ""
        }
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "webp": return "image/webp"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "svg": return "image/svg+xml"
        case "mp4": return "video/mp4"
        case "json": return "application/json; charset=utf-8"
        case "ico": return "image/x-icon"
        default: return "application/octet-stream"
        }
    }
}
