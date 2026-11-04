import Foundation

struct CommandBlock: Equatable {
    let id: UUID
    var command: String
    var output: String
    var exitCode: Int?
    var cwd: String
    var running: Bool
}

enum BlockFeed {
    /// Wraps a user command so the same zsh keeps cwd, then prints a marker.
    /// Empty input returns "". Multiline input is wrapped in braces.
    static func wrapped(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        return "{ \(trimmed); }; printf '\\n__AGENT_TERM_EXIT:%s\\n' $?\n"
    }

    /// Output that belongs to this command.
    /// The cut is the wrapper `{ command; }`, not a search for the command text,
    /// so a later copy of that text does not steal the slice. The exit marker
    /// counts only after that wrapper. Text from an older command stays before it.
    static func output(from screen: String, command: String) -> (text: String, exit: Int?, done: Bool) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return ("", nil, false) }
        let anchor = "{ \(trimmed); }"
        guard let range = screen.range(of: anchor, options: .backwards) else {
            return ("", nil, false)
        }
        var region = String(screen[range.upperBound...])
        if let nl = region.firstIndex(of: "\n") {
            region = String(region[region.index(after: nl)...])
        } else {
            region = ""
        }
        var lines = region.components(separatedBy: "\n")
        var exit: Int?
        var done = false
        if let index = lines.firstIndex(where: { markerExit($0) != nil }) {
            exit = markerExit(lines[index])
            done = true
            lines = Array(lines[..<index])
            if let last = lines.indices.last, lines[last].trimmingCharacters(in: .whitespaces).isEmpty {
                lines.remove(at: last)
            }
        }
        return (trimTrailing(lines.joined(separator: "\n")), exit, done)
    }

    private static func markerExit(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let prefix = "__AGENT_TERM_EXIT:"
        guard trimmed.hasPrefix(prefix) else { return nil }
        return Int(trimmed.dropFirst(prefix.count))
    }

    private static func trimTrailing(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let previous = text.index(before: end)
            guard text[previous].isWhitespace else { break }
            end = previous
        }
        return String(text[..<end])
    }
}
