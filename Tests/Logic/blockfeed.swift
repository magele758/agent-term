import Foundation

var failed = 0

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("PASS \(name)")
    } else {
        failed += 1
        print("FAIL \(name) \(detail)")
    }
}

func eq(
    _ name: String,
    _ got: (text: String, exit: Int?, done: Bool),
    _ text: String,
    _ exit: Int?,
    _ done: Bool
) {
    let ok = got.text == text && got.exit == exit && got.done == done
    check(name, ok, "text=\(got.text.debugDescription) exit=\(String(describing: got.exit)) done=\(got.done)")
}

func screen(_ command: String, _ output: String, _ exit: Int? = nil) -> String {
    let line = String(BlockFeed.wrapped(command).dropLast())
    if let exit {
        return line + "\n" + output + (output.isEmpty ? "" : "\n") + "__AGENT_TERM_EXIT:\(exit)\n"
    }
    return line + "\n" + output
}

@main
struct BlockFeedMain {
    static func main() {
        check("empty wrap", BlockFeed.wrapped(" \n ") == "")
        check("wrap keeps cwd", BlockFeed.wrapped("echo hello").hasPrefix("{ echo hello; }"))

        eq("short command", BlockFeed.output(from: screen("ls", "file.txt", 0), command: "ls"), "file.txt", 0, true)
        eq("printf is not the wrapper", BlockFeed.output(from: screen("printf", "hello", 0), command: "printf"), "hello", 0, true)
        eq("command repeated in output", BlockFeed.output(from: screen("echo hello", "echo hello\nworld", 0), command: "echo hello"), "echo hello\nworld", 0, true)
        eq("text after marker is dropped", BlockFeed.output(from: screen("echo hello", "hello", 0) + "echo hello\n", command: "echo hello"), "hello", 0, true)
        eq("still running", BlockFeed.output(from: screen("echo hello", "hello"), command: "echo hello"), "hello", nil, false)
        eq("nonzero", BlockFeed.output(from: screen("false", "", 1), command: "false"), "", 1, true)
        eq("not echoed yet", BlockFeed.output(from: "prompt\n__AGENT_TERM_EXIT:0\n", command: "echo hello"), "", nil, false)

        let stale = screen("ls", "file.txt", 0) + screen("echo hello", "hello")
        eq("older marker ignored", BlockFeed.output(from: stale, command: "echo hello"), "hello", nil, false)

        eq("multiline", BlockFeed.output(from: screen("echo a\necho b", "a\nb", 0), command: "echo a\necho b"), "a\nb", 0, true)

        exit(failed == 0 ? 0 : 1)
    }
}
