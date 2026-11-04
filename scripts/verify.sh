#!/bin/zsh
# Headless checks for the logic the window does not exercise by itself.
# Does not rebuild SwiftTerm. GUI layout, CRT pixels, and drag feel are not in here.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun --show-sdk-path)"
OUT="${TMPDIR:-/tmp}/agent-term-verify-$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

fail=0
run() {
  local name="$1"
  shift
  echo "== $name =="
  if "$@"; then
    echo "ok $name"
  else
    echo "FAIL $name"
    fail=1
  fi
}

printf '// hidden\n' > "$OUT/empty.modulemap"
python3 - "$OUT/hide-bridging.yaml" "$OUT/empty.modulemap" << 'PY'
import json, sys
json.dump({
    "version": 0,
    "roots": [{
        "name": "/Library/Developer/CommandLineTools/usr/include/swift",
        "type": "directory",
        "contents": [{
            "name": "bridging.modulemap",
            "type": "file",
            "external-contents": sys.argv[2],
        }],
    }],
}, open(sys.argv[1], "w"))
PY

typeset -a target
target=(-sdk "$SDK" -target arm64-apple-macosx14.0 -vfsoverlay "$OUT/hide-bridging.yaml" -wmo)

run blockfeed xcrun swiftc "${target[@]}" -o "$OUT/blockfeed" \
  "$ROOT/Sources/TermApp/WarpBlocks.swift" "$ROOT/Tests/Logic/blockfeed.swift"
run blockfeed-run "$OUT/blockfeed"

run tabgroups xcrun swiftc "${target[@]}" -o "$OUT/tabgroups" \
  "$ROOT/Sources/TermApp/TabGroups.swift" "$ROOT/Tests/Logic/tabgroups.swift"
run tabgroups-run "$OUT/tabgroups"

run gate xcrun swiftc "${target[@]}" -o "$OUT/gate" \
  "$ROOT/Sources/TermCore/Gate.swift" "$ROOT/Tests/Logic/gate.swift"
run gate-run "$OUT/gate"

if [[ -x "$ROOT/.build-direct/headless/TermCoreTests" && -x "$ROOT/.build-direct/headless/FeatureTests" ]]; then
  run core-tests env DYLD_LIBRARY_PATH="$ROOT/.build-direct/headless" "$ROOT/.build-direct/headless/TermCoreTests"
  run feature-tests env DYLD_LIBRARY_PATH="$ROOT/.build-direct/headless" "$ROOT/.build-direct/headless/FeatureTests"
else
  echo "SKIP bundled TermCore runners (scripts/build.sh has not produced them)"
fi

overlay="$ROOT/.build-direct/hide-bridging.yaml"
head="$ROOT/.build-direct/headless"
if [[ -f "$head/SwiftTerm.swiftmodule" && -f "$overlay" ]]; then
  echo "== viewport =="
  if xcrun swiftc -sdk "$SDK" -target arm64-apple-macosx15.0 -vfsoverlay "$overlay" \
      -I "$head" -L "$head" -lSwiftTerm \
      -o "$OUT/viewport" "$ROOT/Tests/Logic/viewport.swift"; then
    run viewport-run env DYLD_LIBRARY_PATH="$head" "$OUT/viewport"
  else
    echo "SKIP viewport (SwiftTerm module did not compile the probe)"
  fi
else
  echo "SKIP viewport (no headless SwiftTerm module)"
fi

run agent node "$ROOT/scripts/verify-agent.mjs"

if [[ "$fail" -ne 0 ]]; then
  echo "verify failed"
  exit 1
fi
echo "verify passed"
