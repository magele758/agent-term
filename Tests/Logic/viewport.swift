import Foundation
import SwiftTerm

final class Sink: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}

let sink = Sink()
let term = Terminal(delegate: sink, options: TerminalOptions(cols: 40, rows: 6))
term.setup()
var bytes: [UInt8] = []
for i in 1...20 {
    bytes.append(contentsOf: Array("line \(i)\n".utf8))
}
bytes.append(contentsOf: Array("__AGENT_TERM_EXIT:0\n".utf8))
term.feed(byteArray: bytes)

let head = term.getText(
    start: Position(col: 0, row: 0),
    end: Position(col: term.cols - 1, row: term.rows - 1)
)
var visible = ""
for row in 0..<term.rows {
    let line = term.getLine(row: row)?.translateToString(trimRight: true) ?? ""
    if visible.isEmpty == false { visible += "\n" }
    visible += line
}

let marker = "__AGENT_TERM_EXIT:0"
if head.contains(marker) {
    print("PASS getText kept the exit marker on this buffer")
} else if visible.contains(marker) {
    print("KNOWN getText misses a marker that getLine still shows. Block mode reads getText.")
} else {
    print("FAIL viewport probe saw the marker in neither buffer")
    print("HEAD \(head.debugDescription)")
    print("VISIBLE \(visible.debugDescription)")
    exit(1)
}
exit(0)
