import Foundation
import Darwin

// Asks, the run phase, and the ask directory belong to one window token.
// Approving window A never writes window B's .res.

enum ApprovalPreview {
    static let limit = 80
    static func make(_ command: String) -> String {
        let flat = command.replacingOccurrences(of: "\n", with: " ")
        if flat.count <= limit { return flat }
        return String(flat.prefix(limit))
    }
}

final class WindowControlPlane {
    private struct Ask {
        var id: String
        var command: String
    }
    private struct State {
        var running = false
        var askDir: URL?
        var asks: [Ask] = []
    }

    private let lock = NSLock()
    private var states: [UUID: State] = [:]

    func begin(token: UUID, askDir: URL) {
        lock.lock(); defer { lock.unlock() }
        var state = states[token] ?? State()
        state.askDir = askDir
        state.running = true
        states[token] = state
    }

    func setRunning(token: UUID, _ running: Bool) {
        lock.lock(); defer { lock.unlock() }
        var state = states[token] ?? State()
        state.running = running
        states[token] = state
    }

    @discardableResult
    func noteAsk(token: UUID, id: String, command: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var state = states[token] ?? State()
        if state.asks.contains(where: { $0.id == id }) { return false }
        state.asks.append(Ask(id: id, command: command))
        states[token] = state
        return true
    }

    func command(token: UUID, id: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return states[token]?.asks.first { $0.id == id }?.command
    }

    /// idle | working | waiting_approval. A pending ask wins over a live run.
    func phase(token: UUID) -> String {
        lock.lock(); defer { lock.unlock() }
        guard let state = states[token] else { return "idle" }
        if state.asks.isEmpty == false { return "waiting_approval" }
        return state.running ? "working" : "idle"
    }

    func pendingApprovals(token: UUID) -> [[String: String]] {
        lock.lock(); defer { lock.unlock() }
        return (states[token]?.asks ?? []).map {
            ["id": $0.id, "command_preview": ApprovalPreview.make($0.command)]
        }
    }

    /// Writes only this token's ask directory. The same id on another token is left alone.
    @discardableResult
    func respond(token: UUID, id: String, allow: Bool) -> Bool {
        lock.lock()
        guard var state = states[token],
              let index = state.asks.firstIndex(where: { $0.id == id }),
              let dir = state.askDir else {
            lock.unlock()
            return false
        }
        state.asks.remove(at: index)
        states[token] = state
        lock.unlock()
        return Self.writeResult(dir: dir, id: id, allow: allow)
    }

    func forget(token: UUID) {
        lock.lock(); defer { lock.unlock() }
        states.removeValue(forKey: token)
    }

    private static func writeResult(dir: URL, id: String, allow: Bool) -> Bool {
        let body = allow ? "allow" : "deny"
        let tmp = dir.appendingPathComponent(id + ".res.tmp")
        let res = dir.appendingPathComponent(id + ".res")
        do {
            try body.write(to: tmp, atomically: true, encoding: .utf8)
            if FileManager.default.fileExists(atPath: res.path) {
                _ = try FileManager.default.replaceItemAt(res, withItemAt: tmp)
            }
            if FileManager.default.fileExists(atPath: tmp.path) {
                try FileManager.default.moveItem(at: tmp, to: res)
            }
            return FileManager.default.fileExists(atPath: res.path)
        } catch {
            return false
        }
    }
}

protocol AtctlHandler: AnyObject {
    func atctlListLayout() -> [String: Any]
    func atctlStatus() -> [String: Any]
    func atctlDo(method: String, payload: [String: Any]) -> (ok: Bool, body: [String: Any], error: String?)
}

enum AtctlProtocol {
    enum Op: String { case ls, status, `do` }

    struct Request {
        var op: Op
        var method: String?
        var payload: [String: Any]
    }

    static let maxLineBytes = 1 << 20

    static func decodeRequest(_ line: Data) -> Result<Request, AtctlError> {
        guard let obj = try? JSONSerialization.jsonObject(with: line),
              let dict = obj as? [String: Any] else {
            return .failure(AtctlError("invalid json request"))
        }
        guard let opRaw = dict["op"] as? String, let op = Op(rawValue: opRaw) else {
            return .failure(AtctlError("unknown op: \(String(describing: dict["op"]))"))
        }
        var method: String?
        if op == .do {
            guard let m = dict["method"] as? String, !m.isEmpty else {
                return .failure(AtctlError("do requires method"))
            }
            method = m
        }
        let rawPayload = dict["payload"]
        if let p = rawPayload, !(p is NSNull), !(p is [String: Any]) {
            return .failure(AtctlError("payload must be an object"))
        }
        return .success(Request(op: op, method: method, payload: (rawPayload as? [String: Any]) ?? [:]))
    }

    static func encodeRequest(op: String, method: String? = nil, payload: [String: Any]? = nil) -> Data {
        var obj: [String: Any] = ["op": op]
        if let method { obj["method"] = method }
        if let payload { obj["payload"] = payload }
        return line(obj)
    }

    static func encodeOK(_ data: [String: Any]) -> Data { line(["ok": true, "data": data]) }
    static func encodeError(_ message: String) -> Data { line(["ok": false, "error": message]) }

    static func decodeResponse(_ line: Data) -> (ok: Bool, data: [String: Any], error: String?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: line),
              let dict = obj as? [String: Any], let ok = dict["ok"] as? Bool else { return nil }
        return (ok, dict["data"] as? [String: Any] ?? [:], dict["error"] as? String)
    }

    static func respond(to line: Data, handler: AtctlHandler) -> Data {
        switch decodeRequest(line) {
        case .failure(let e):
            return encodeError(e.message)
        case .success(let req):
            switch req.op {
            case .ls: return encodeOK(handler.atctlListLayout())
            case .status: return encodeOK(handler.atctlStatus())
            case .do:
                let r = handler.atctlDo(method: req.method ?? "", payload: req.payload)
                return r.ok ? encodeOK(r.body) : encodeError(r.error ?? "failed")
            }
        }
    }

    private static func line(_ obj: [String: Any]) -> Data {
        var d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))
            ?? Data("{\"ok\":false,\"error\":\"encode failed\"}".utf8)
        d.append(0x0A)
        return d
    }
}

struct AtctlError: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

final class AtctlServer: @unchecked Sendable {
    static func defaultSocketPath() -> String {
        if let env = ProcessInfo.processInfo.environment["AGENT_TERM_ATCTL_SOCK"], !env.isEmpty {
            return (env as NSString).expandingTildeInPath
        }
        return NSHomeDirectory() + "/.agent-term/atctl.sock"
    }

    let path: String
    private weak var handler: AtctlHandler?
    private let callbackQueue: DispatchQueue
    private let handlerTimeout: TimeInterval
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var running = false
    private var acceptDone: DispatchSemaphore?
    private let connQueue = DispatchQueue(label: "atctl.conn", qos: .userInitiated, attributes: .concurrent)

    init(path: String? = nil, handler: AtctlHandler, callbackQueue: DispatchQueue = .main, handlerTimeout: TimeInterval = 10) {
        self.path = path ?? AtctlServer.defaultSocketPath()
        self.handler = handler
        self.callbackQueue = callbackQueue
        self.handlerTimeout = handlerTimeout
    }

    deinit { stop() }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    func start() throws {
        lock.lock(); defer { lock.unlock() }
        guard !running else { return }

        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try? FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }

        var addr = sockaddr_un()
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < maxLen else { throw AtctlError("socket path too long: \(path)") }

        if Self.probeAlive(path: path) { throw AtctlError("socket already in use: \(path)") }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AtctlError("socket() failed: \(String(cString: strerror(errno)))") }
        addr.sun_family = sa_family_t(AF_UNIX)
        Self.fill(&addr, path: path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let msg = String(cString: strerror(errno)); close(fd)
            throw AtctlError("bind failed: \(msg)")
        }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else {
            let msg = String(cString: strerror(errno)); close(fd); unlink(path)
            throw AtctlError("listen failed: \(msg)")
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        listenFD = fd
        running = true
        let done = DispatchSemaphore(value: 0)
        acceptDone = done
        let t = Thread { [weak self] in
            self?.acceptLoop(fd)
            done.signal()
        }
        t.name = "atctl.accept"
        t.stackSize = 512 * 1024
        t.start()
    }

    func stop() {
        lock.lock()
        guard running else { lock.unlock(); return }
        running = false
        let fd = listenFD, done = acceptDone
        listenFD = -1; acceptDone = nil
        lock.unlock()
        _ = done?.wait(timeout: .now() + 2)
        close(fd)
        unlink(path)
    }

    private static func fill(_ addr: inout sockaddr_un, path: String) {
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: cap) { p in
                _ = path.withCString { strlcpy(p, $0, cap) }
            }
        }
    }

    private static func probeAlive(path: String) -> Bool {
        guard access(path, F_OK) == 0 else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        fill(&addr, path: path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return rc == 0
    }

    private var stillRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func acceptLoop(_ fd: Int32) {
        while stillRunning {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let n = poll(&pfd, 1, 100)
            if n <= 0 { continue }
            let c = accept(fd, nil, nil)
            if c < 0 { continue }
            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            connQueue.async { [weak self] in self?.serve(c) }
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while stillRunning {
            let n = read(c, &chunk, chunk.count)
            if n <= 0 { break }
            buf.append(chunk, count: n)
            while let nl = buf.firstIndex(of: 0x0A) {
                let line = buf.subdata(in: buf.startIndex..<nl)
                buf.removeSubrange(buf.startIndex...nl)
                if line.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) { continue }
                if !write(all: dispatch(line), to: c) { return }
            }
            if buf.count > AtctlProtocol.maxLineBytes {
                _ = write(all: AtctlProtocol.encodeError("request too large"), to: c)
                return
            }
        }
        if !buf.isEmpty, buf.contains(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D }) {
            _ = write(all: dispatch(buf), to: c)
        }
    }

    private func dispatch(_ line: Data) -> Data {
        if case .failure(let e) = AtctlProtocol.decodeRequest(line) {
            return AtctlProtocol.encodeError(e.message)
        }
        let sem = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        callbackQueue.async { [weak self] in
            if let h = self?.handler {
                box.set(AtctlProtocol.respond(to: line, handler: h))
            } else {
                box.set(AtctlProtocol.encodeError("handler gone"))
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + handlerTimeout) == .timedOut {
            return AtctlProtocol.encodeError("handler timeout")
        }
        return box.value
    }

    private func write(all data: Data, to fd: Int32) -> Bool {
        var off = 0
        return data.withUnsafeBytes { raw -> Bool in
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }
}

private final class ResponseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    var value: Data { lock.lock(); defer { lock.unlock() }; return data }
}
