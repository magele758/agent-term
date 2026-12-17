import Foundation

public enum Verdict: Equatable {
    case allow
    case deny(String)
    case ask(String)
}

public struct Rule: Equatable {
    public let prefix: String
    public let verdict: Verdict
    public init(prefix: String, verdict: Verdict) {
        self.prefix = prefix
        self.verdict = verdict
    }
}

public final class Gate {
    public static let defaultRules: [Rule] = [
        Rule(prefix: "curl", verdict: .deny("denied by rule")),
        Rule(prefix: "ssh", verdict: .deny("denied by rule")),
        Rule(prefix: "git push", verdict: .deny("denied by rule")),
        Rule(prefix: "rm -rf", verdict: .deny("denied by rule")),
    ]

    private let rules: [Rule]
    private var waiting: [String] = []

    public init(rules: [Rule]) {
        self.rules = rules
    }

    /// `~/.agent-term/gate-rules.json`, or `AGENT_TERM_GATE_RULES` when set.
    public static func rulesPath() -> String {
        if let env = ProcessInfo.processInfo.environment["AGENT_TERM_GATE_RULES"], env.isEmpty == false {
            return (env as NSString).expandingTildeInPath
        }
        return NSHomeDirectory() + "/.agent-term/gate-rules.json"
    }

    /// Missing or unreadable file uses `defaultRules`. A readable JSON array replaces them.
    public static func loadRules(from path: String) -> [Rule] {
        guard let data = FileManager.default.contents(atPath: path) else { return defaultRules }
        guard let rows = try? JSONDecoder().decode([RuleFile].self, from: data) else { return defaultRules }
        return rows.map { $0.rule }
    }

    public static func loadRules() -> [Rule] {
        loadRules(from: rulesPath())
    }

    // Every segment zsh -c would run is judged. deny wins before ask; allow only if every segment allows.
    // ponytail: not a full zsh grammar. Anything the splitter cannot prove simple falls to .ask.
    public func check(_ command: String) -> Verdict {
        let full = commandKey(command)
        if full.isEmpty { return .deny("empty") }
        let parsed = GateParser.segments(of: Array(full.unicodeScalars))
        if parsed.segments.isEmpty {
            return parsed.complete ? .deny("empty") : .ask(full)
        }
        var firstAsk: String?
        for segment in parsed.segments {
            switch verdict(forSegment: segment) {
            case .deny(let reason):
                return .deny(reason)
            case .ask(let line):
                if firstAsk == nil { firstAsk = line }
            case .allow:
                break
            }
        }
        if let firstAsk { return .ask(firstAsk) }
        if parsed.complete == false { return .ask(full) }
        return .allow
    }

    public var pending: [String] { waiting }

    public func ask(_ command: String) {
        guard case .ask(let line) = check(command), !waiting.contains(line) else { return }
        waiting.append(line)
    }

    public func resolve(_ command: String, allow: Bool) -> Verdict {
        let line = commandKey(command)
        if let i = waiting.firstIndex(of: line) { waiting.remove(at: i) }
        return allow ? .allow : .deny("denied by user")
    }

    private func verdict(forSegment segment: String) -> Verdict {
        var key = Substring(segment)
        while let first = key.first, first == "{" || first == "!" {
            key = key.dropFirst().drop { $0.isWhitespace }
        }
        let line = String(key)
        for rule in rules where rule.prefix.isEmpty == false && line.hasPrefix(rule.prefix) {
            switch rule.verdict {
            case .allow:
                return .allow
            case .deny(let reason):
                return .deny(reason)
            case .ask:
                return .ask(line)
            }
        }
        return .ask(line)
    }

    private func commandKey(_ command: String) -> String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct RuleFile: Decodable {
    let prefix: String
    let verdict: String
    let reason: String?

    var rule: Rule {
        switch verdict {
        case "allow":
            return Rule(prefix: prefix, verdict: .allow)
        case "deny":
            return Rule(prefix: prefix, verdict: .deny(reason ?? "denied by rule"))
        default:
            return Rule(prefix: prefix, verdict: .ask(prefix))
        }
    }
}

enum GateParser {
    typealias Scalars = [Unicode.Scalar]

    static func segments(of chars: Scalars) -> (segments: [String], complete: Bool) {
        var out: [String] = []
        var i = 0
        let ok = scan(chars, &i, closing: false, out: &out)
        return (out, ok)
    }

    private static func text(_ s: Scalars) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: s)
        return String(view)
    }

    // Returns false on unterminated quote/substitution. With closing, stops after the matching ")".
    private static func scan(_ c: Scalars, _ i: inout Int, closing: Bool, out: inout [String]) -> Bool {
        var cur = Scalars()
        func flush() {
            let t = text(cur).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            cur.removeAll()
        }
        while i < c.count {
            let ch = c[i]
            switch ch {
            case "\\":
                cur.append(ch)
                if i + 1 < c.count { cur.append(c[i + 1]) }
                i += 2
            case "'":
                guard let end = c[(i + 1)...].firstIndex(of: "'") else { return false }
                cur.append(contentsOf: c[i...end])
                i = end + 1
            case "\"":
                let start = i
                i += 1
                guard skipDouble(c, &i, out: &out) else { return false }
                cur.append(contentsOf: c[start..<i])
            case "`":
                let start = i
                i += 1
                guard skipBacktick(c, &i, out: &out) else { return false }
                cur.append(contentsOf: c[start..<i])
            case "$" where i + 1 < c.count && c[i + 1] == "'":
                let start = i
                i += 2
                while i < c.count, c[i] != "'" { i += c[i] == "\\" ? 2 : 1 }
                guard i < c.count else { return false }
                i += 1
                cur.append(contentsOf: c[start..<i])
            case "$" where i + 1 < c.count && c[i + 1] == "(",
                 "<" where i + 1 < c.count && c[i + 1] == "(",
                 ">" where i + 1 < c.count && c[i + 1] == "(":
                let start = i
                i += 2
                guard scan(c, &i, closing: true, out: &out) else { return false }
                cur.append(contentsOf: c[start..<i])
            case ")":
                flush()
                i += 1
                if closing { return true }
            case "\n", "\r", ";", "(":
                flush()
                i += 1
            case "|":
                flush()
                i += 1
                if i < c.count, c[i] == "|" || c[i] == "&" { i += 1 }
            case "&":
                let redirect = (cur.last == ">" || cur.last == "<") || (i + 1 < c.count && c[i + 1] == ">")
                if redirect {
                    cur.append(ch)
                    i += 1
                } else {
                    flush()
                    i += 1
                    if i < c.count, c[i] == "&" { i += 1 }
                }
            default:
                cur.append(ch)
                i += 1
            }
        }
        flush()
        return !closing
    }

    private static func skipDouble(_ c: Scalars, _ i: inout Int, out: inout [String]) -> Bool {
        while i < c.count {
            switch c[i] {
            case "\\": i += 2
            case "\"": i += 1; return true
            case "`":
                i += 1
                guard skipBacktick(c, &i, out: &out) else { return false }
            case "$" where i + 1 < c.count && c[i + 1] == "(":
                i += 2
                guard scan(c, &i, closing: true, out: &out) else { return false }
            default: i += 1
            }
        }
        return false
    }

    private static func skipBacktick(_ c: Scalars, _ i: inout Int, out: inout [String]) -> Bool {
        var inner = Scalars()
        while i < c.count {
            if c[i] == "\\", i + 1 < c.count, c[i + 1] == "`" || c[i + 1] == "\\" {
                inner.append(c[i + 1])
                i += 2
            } else if c[i] == "`" {
                i += 1
                var j = 0
                return scan(inner, &j, closing: false, out: &out)
            } else {
                inner.append(c[i])
                i += 1
            }
        }
        return false
    }
}
