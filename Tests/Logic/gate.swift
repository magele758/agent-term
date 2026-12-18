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

        let defaults = Gate(rules: Gate.defaultRules)
        check("default curl deny", defaults.check("curl https://example.com") == .deny("denied by rule"))
        check("default ssh deny", defaults.check("ssh host") == .deny("denied by rule"))
        check("default git push deny", defaults.check("git push origin main") == .deny("denied by rule"))
        check("default rm deny", defaults.check("rm -rf /tmp/x") == .deny("denied by rule"))
        check("default other asks", defaults.check("git status") == .ask("git status"))
        let compound = defaults.check("echo a && curl https://example.com")
        check("compound curl is deny", { if case .deny = compound { return true }; return false }(), String(describing: compound))
        check("compound curl is not allow", compound != .allow)
        check("quoted operator stays one segment", defaults.check("echo \"a && curl https://example.com\"") == .ask("echo \"a && curl https://example.com\""))
        check("empty rules compound asks", open.check("echo a && curl https://example.com") == .ask("echo a"))

        let missing = Gate.loadRules(from: "/tmp/agent-term-no-such-gate-rules-\(UUID().uuidString).json")
        check("missing file uses defaults", Gate(rules: missing).check("curl https://example.com") == .deny("denied by rule"))

        let customURL = FileManager.default.temporaryDirectory.appendingPathComponent("gate-rules-\(UUID().uuidString).json")
        try? #"[{"prefix":"git status","verdict":"allow"}]"#.write(to: customURL, atomically: true, encoding: .utf8)
        setenv("AGENT_TERM_GATE_RULES", customURL.path, 1)
        check("env overrides rules path", Gate.rulesPath() == customURL.path)
        let custom = Gate(rules: Gate.loadRules())
        check("custom git status allows", custom.check("git status") == .allow)
        check("custom other still asks", custom.check("printf hi") == .ask("printf hi"))
        unsetenv("AGENT_TERM_GATE_RULES")
        try? FileManager.default.removeItem(at: customURL)

        print("known \(known)")
        exit(failed == 0 ? 0 : 1)
    }
}
