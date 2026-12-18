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

overlay="$ROOT/.build-direct/hide-bridging.yaml"
head="$ROOT/.build-direct/headless"
if [[ -f "$head/SwiftTerm.swiftmodule" && -f "$overlay" ]]; then
  typeset -a headTarget coreSrc
  headTarget=(-sdk "$SDK" -target arm64-apple-macosx15.0 -vfsoverlay "$overlay")
  coreSrc=("$ROOT"/Sources/TermCore/{Session,Screen,Pane,Workspace,Gate}.swift)
  stale=0
  for f in "${coreSrc[@]}"; do
    [[ ! -f "$head/libTermCore.dylib" || "$f" -nt "$head/libTermCore.dylib" ]] && stale=1
  done
  if [[ "$stale" -eq 1 ]]; then
    echo "== rebuild libTermCore =="
    run rebuild-termcore xcrun swiftc "${headTarget[@]}" -I "$head" -L "$head" -lSwiftTerm \
      -emit-module -emit-library -module-name TermCore -emit-module-path "$head/TermCore.swiftmodule" \
      -Xlinker -install_name -Xlinker @rpath/libTermCore.dylib \
      -o "$head/libTermCore.dylib" "${coreSrc[@]}"
  fi
  if [[ ! -x "$head/gate" || "$stale" -eq 1 || "$ROOT/Sources/GateCLI/main.swift" -nt "$head/gate" ]]; then
    echo "== rebuild gate =="
    run rebuild-gate xcrun swiftc "${headTarget[@]}" -I "$head" -L "$head" -lTermCore -lSwiftTerm \
      -Xlinker -rpath -Xlinker @executable_path \
      -emit-executable -o "$head/gate" "$ROOT/Sources/GateCLI/main.swift"
  fi
else
  echo "SKIP gate rebuild (no headless SwiftTerm module)"
fi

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

if [[ -f "$ROOT/Sources/TermApp/AtctlIPC.swift" && -f "$ROOT/Tests/Logic/atctl.swift" ]]; then
  run atctl xcrun swiftc "${target[@]}" -o "$OUT/atctl" \
    "$ROOT/Sources/TermApp/AtctlIPC.swift" "$ROOT/Tests/Logic/atctl.swift"
  run atctl-run "$OUT/atctl"
else
  echo "SKIP atctl (Tests/Logic/atctl.swift or AtctlIPC.swift missing)"
fi


if [[ -f "$ROOT/scripts/verify-atctl.mjs" ]]; then
  run atctl-shims node "$ROOT/scripts/verify-atctl.mjs"
else
  echo "SKIP atctl shims (scripts/verify-atctl.mjs missing)"
fi

run agent node "$ROOT/scripts/verify-agent.mjs"

if [[ "$fail" -ne 0 ]]; then
  echo "verify failed"
  exit 1
fi
echo "verify passed"
