import Foundation
import Darwin

var failed = 0

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("PASS \(name)")
    } else {
        failed += 1
        print("FAIL \(name) \(detail)")
    }
}

final class MockHandler: AtctlHandler {
    func atctlListLayout() -> [String: Any] {
        ["spaces": [["id": "sp1", "tabs": [["id": "tb1", "terminals": [["terminal": "t1", "pane": "p1", "status": "idle"]]]]]]]
    }
    func atctlStatus() -> [String: Any] { ["focused_pane": "p1", "pending_approvals": []] }
    func atctlDo(method: String, payload: [String: Any]) -> (ok: Bool, body: [String: Any], error: String?) {
        if method == "pane.focus", let pane = payload["pane"] as? String {
            return (true, ["focused": pane], nil)
        }
        return (false, [:], "unsupported method: \(method)")
    }
}

final class TwoWindowHandler: AtctlHandler {
    let plane = WindowControlPlane()
    let windowA = UUID()
    let windowB = UUID()
    var focus: UUID

    init() { focus = windowA }

    func atctlListLayout() -> [String: Any] {
        [
            "spaces": [[
                "id": "agent-term",
                "tabs": [
                    ["id": "ta", "terminals": [["pane": "pa", "status": plane.phase(token: windowA)]]],
                    ["id": "tb", "terminals": [["pane": "pb", "status": plane.phase(token: windowB)]]],
                ],
            ]],
        ]
    }

    func atctlStatus() -> [String: Any] {
        ["pending_approvals": plane.pendingApprovals(token: focus)]
    }

    func atctlDo(method: String, payload: [String: Any]) -> (ok: Bool, body: [String: Any], error: String?) {
        guard method == "approval.respond" else {
            return (false, [:], "unsupported method: \(method)")
        }
        guard let id = payload["id"] as? String, id.isEmpty == false else {
            return (false, [:], "id required")
        }
        guard let allow = payload["allow"] as? Bool else {
            return (false, [:], "allow required")
        }
        guard plane.respond(token: focus, id: id, allow: allow) else {
            return (false, [:], "no such approval")
        }
        return (true, ["id": id, "allow": allow], nil)
    }
}

func roundTrip(_ path: String, _ send: Data) -> [Data] {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutablePointer(to: &addr.sun_path) {
        $0.withMemoryRebound(to: CChar.self, capacity: 104) { p in _ = path.withCString { strlcpy(p, $0, 104) } }
    }
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard rc == 0 else { return [] }
    var tv = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = send.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    shutdown(fd, SHUT_WR)
    var out = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = read(fd, &chunk, chunk.count)
        if n <= 0 { break }
        out.append(chunk, count: n)
    }
    return out.split(separator: 0x0A).map { Data($0) }
}

func statuses(_ layout: [String: Any]?) -> [String] {
    let spaces = layout?["spaces"] as? [[String: Any]]
    let tabs = spaces?.first?["tabs"] as? [[String: Any]]
    return (tabs ?? []).compactMap { tab in
        let terms = tab["terminals"] as? [[String: Any]]
        return terms?.first?["status"] as? String
    }
}

func runTests() {
    if case .success(let r) = AtctlProtocol.decodeRequest(Data(#"{"op":"do","method":"approval.respond","payload":{"id":"a","allow":true}}"#.utf8)) {
        check("decode approval.respond", r.method == "approval.respond" && r.payload["id"] as? String == "a" && r.payload["allow"] as? Bool == true)
    } else { check("decode approval.respond", false) }
    check("decode garbage", { if case .failure = AtctlProtocol.decodeRequest(Data("nope{".utf8)) { return true }; return false }())

    let dir = NSTemporaryDirectory() + "atctl-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let path = dir + "/s.sock"
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let handler = MockHandler()
    let q = DispatchQueue(label: "atctl.test.cb")
    let server = AtctlServer(path: path, handler: handler, callbackQueue: q)
    do { try server.start() } catch { check("server start", false, "\(error)"); return }
    let lines = roundTrip(path, AtctlProtocol.encodeRequest(op: "ls"))
    let ls = lines.first.flatMap { AtctlProtocol.decodeResponse($0) }
    let paneStatus = statuses(ls?.data).first
    check("ls status field", ls?.ok == true && paneStatus == "idle", String(describing: paneStatus))
    server.stop()
    check("stop unlinks", !FileManager.default.fileExists(atPath: path))

    let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("atctl-asks-\(UUID().uuidString)", isDirectory: true)
    let dirA = root.appendingPathComponent("a", isDirectory: true)
    let dirB = root.appendingPathComponent("b", isDirectory: true)
    try? FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let windows = TwoWindowHandler()
    windows.plane.begin(token: windows.windowA, askDir: dirA)
    windows.plane.begin(token: windows.windowB, askDir: dirB)
    check("working before ask", windows.plane.phase(token: windows.windowA) == "working")
    let long = String(repeating: "rm -rf ", count: 20) + "\ncurl"
    check("noted A", windows.plane.noteAsk(token: windows.windowA, id: "same", command: long))
    check("noted B same id", windows.plane.noteAsk(token: windows.windowB, id: "same", command: "echo b"))
    check("A waiting_approval", windows.plane.phase(token: windows.windowA) == "waiting_approval")
    check("B waiting_approval", windows.plane.phase(token: windows.windowB) == "waiting_approval")
    let preview = windows.plane.pendingApprovals(token: windows.windowA).first?["command_preview"] ?? ""
    check("preview truncated", preview.count == ApprovalPreview.limit && preview.hasPrefix("rm -rf") && preview.contains("\n") == false, preview)

    windows.focus = windows.windowA
    let layout = windows.atctlListLayout()
    check("layout statuses", statuses(layout) == ["waiting_approval", "waiting_approval"], String(describing: statuses(layout)))
    let pending = windows.atctlStatus()["pending_approvals"] as? [[String: String]]
    check("status pending is focused window", pending?.count == 1 && pending?.first?["id"] == "same" && pending?.first?["command_preview"] == preview)

    let raw = AtctlProtocol.encodeRequest(op: "do", method: "approval.respond", payload: ["id": "same", "allow": true])
    let body = raw.prefix(raw.count - 1)
    let responded = AtctlProtocol.decodeResponse(AtctlProtocol.respond(to: Data(body), handler: windows))
    check("approval.respond allow", responded?.ok == true && responded?.data["allow"] as? Bool == true, String(describing: responded))
    let resA = (try? String(contentsOf: dirA.appendingPathComponent("same.res"), encoding: .utf8)) ?? ""
    let resB = FileManager.default.fileExists(atPath: dirB.appendingPathComponent("same.res").path)
    check("window A res is allow", resA == "allow", resA)
    check("window B res untouched", resB == false)
    check("A back to working", windows.plane.phase(token: windows.windowA) == "working")
    check("B still waiting", windows.plane.phase(token: windows.windowB) == "waiting_approval")

    windows.focus = windows.windowB
    let denied = AtctlProtocol.decodeResponse(AtctlProtocol.respond(
        to: Data(AtctlProtocol.encodeRequest(op: "do", method: "approval.respond", payload: ["id": "same", "allow": false]).dropLast()),
        handler: windows))
    check("approval.respond deny", denied?.ok == true && denied?.data["allow"] as? Bool == false)
    let resBBody = (try? String(contentsOf: dirB.appendingPathComponent("same.res"), encoding: .utf8)) ?? ""
    check("window B res is deny", resBBody == "deny", resBBody)
    check("A res unchanged", (try? String(contentsOf: dirA.appendingPathComponent("same.res"), encoding: .utf8)) == "allow")

    windows.plane.setRunning(token: windows.windowB, false)
    check("B idle after run", windows.plane.phase(token: windows.windowB) == "idle")
    windows.focus = windows.windowA
    let missing = windows.atctlDo(method: "approval.respond", payload: ["id": "same", "allow": true])
    check("other window id is not found", missing.ok == false && missing.error == "no such approval", String(describing: missing.error))
    check("stray respond does not rewrite B", (try? String(contentsOf: dirB.appendingPathComponent("same.res"), encoding: .utf8)) == "deny")
}

@main
struct AtctlMain {
    static func main() {
        runTests()
        print(failed == 0 ? "ALL PASS" : "FAILED \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
