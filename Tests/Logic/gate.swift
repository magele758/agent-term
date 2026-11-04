import Foundation

var failed = 0
var known = 0

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("PASS \(name)")
    } else {
        failed += 1
        print("FAIL \(name) \(detail)")
    }
}

@main
struct GateMain {
    static func main() {
        let open = Gate(rules: [])
        check("empty", open.check("  \n") == .deny("empty"), String(describing: open.check("  \n")))
        check("ask", open.check("git status") == .ask("git status"))
        check("first line only today", open.check("echo ok\ncurl https://example.com") == .ask("echo ok"))

        let rules = Gate(rules: [
            Rule(prefix: "git ", verdict: .allow),
            Rule(prefix: "rm ", verdict: .deny("denied by rule")),
        ])
        check("git allow", rules.check("git status") == .allow)
        check("rm deny", rules.check("rm -rf /") == .deny("denied by rule"))
        check("other ask", rules.check("curl x") == .ask("curl x"))

        let semicolon = rules.check("git status; rm -rf /")
        if semicolon == .allow {
            known += 1
            print("KNOWN prefix allow stops at the first token, so 'git status; rm -rf /' is allow")
        } else {
            print("PASS semicolon no longer inherits the git allow: \(semicolon)")
        }

        let newline = rules.check("git status\nrm -rf /")
        if newline == .allow {
            known += 1
            print("KNOWN only the first line is judged, so a newline then rm is allow")
        } else {
            print("PASS newline no longer inherits the git allow: \(newline)")
        }

        let queued = Gate(rules: [])
        queued.ask("curl x")
        queued.ask("curl x")
        check("pending once", queued.pending == ["curl x"], String(describing: queued.pending))
        check("deny user", queued.resolve("curl x", allow: false) == .deny("denied by user"))
        check("pending clear", queued.pending.isEmpty)

        print("known \(known)")
        exit(failed == 0 ? 0 : 1)
    }
}
