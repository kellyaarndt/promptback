import Foundation
import Network

/// A tiny HTTP server on 127.0.0.1 only. Sources (the Claude Code hook now, browser
/// extensions later) POST here. Every request must carry the shared token.
///
///   POST /hook   body: Claude Code hook JSON; headers X-PB-* carry the hook's environment
///   POST /speak  body: {"text": "...", "title": "..."} for any other source
///   POST /control body: {"action": "nextSection"}, any ShortcutAction name
///   POST /open    body: {"page": "sessions"}, opens the hub on that page
///   GET  /health
final class LocalServer {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String] // lowercased names
        let body: Data
    }

    var onRequest: ((Request) -> Int)? // returns an HTTP status

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "promptback.server")
    private let token: String
    private let maxBody = 4 * 1024 * 1024

    init(port: UInt16, token: String) throws {
        self.token = token
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        listener = try NWListener(using: params)
    }

    func start() {
        listener?.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        listener?.stateUpdateHandler = { state in
            if case .failed(let err) = state { NSLog("PromptBack server failed: \(err)") }
        }
        listener?.start(queue: queue)
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self = self else { return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if buf.count > self.maxBody { return self.respond(conn, 413) }

            if let req = self.parse(buf) {
                self.route(conn, req)
            } else if done || error != nil {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    /// Returns a request once headers and the full body have arrived.
    private func parse(_ buf: Data) -> Request? {
        guard let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: buf[buf.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            headers[line[..<c].lowercased()] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        guard buf.count - bodyStart >= length else { return nil }
        return Request(method: String(parts[0]), path: String(parts[1]), headers: headers,
                       body: buf.subdata(in: bodyStart..<(bodyStart + length)))
    }

    private func route(_ conn: NWConnection, _ req: Request) {
        if req.method == "GET", req.path == "/health" { return respond(conn, 200, body: "ok") }
        guard req.headers["x-promptback-token"] == token else { return respond(conn, 401) }
        let reqCopy = req
        DispatchQueue.main.async {
            let status = self.onRequest?(reqCopy) ?? 404
            self.queue.async { self.respond(conn, status) }
        }
    }

    private func respond(_ conn: NWConnection, _ status: Int, body: String = "") {
        let text = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        conn.send(content: Data(text.utf8), completion: .contentProcessed { _ in conn.cancel() })
    }
}
