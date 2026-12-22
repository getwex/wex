#!/bin/zsh
# Replays a captured UI bug folder in an isolated Debug copy of Wex:
# - Own bundle ID, HOME, TMUX_TMPDIR, and TestDoor (never touches /Applications/Wex.app)
# - Restores window/canvas state via the existing RestartHandoff loader
# - Replays recorded clicks and drags through TestDoor
# - Optionally captures a post-replay report (--capture-after)
# - Cleanly quits the test copy, stops its isolated tmux server with `tmux -S <socket> kill-server`,
#   and queues scratch cleanup in pending-deletions.md (never `rm -rf`).
#
# Usage:
#   macos/bug-replay.sh <bug-folder> [--name <id>] [--capture-after] [--keep]
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 <bug-folder> [--name <id>] [--capture-after] [--keep]" >&2
  exit 1
fi

BUG_DIR="${1:A}"
shift
NAME="replay-$(date +%H%M%S)"
CAPTURE_AFTER=false
KEEP=false

while [ $# -gt 0 ]; do
  case "$1" in
    --name) NAME="$2"; shift 2 ;;
    --capture-after) CAPTURE_AFTER=true; shift ;;
    --keep) KEEP=true; shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="${0:A:h}"
WT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
BUILD_APP="$WT/macos/build/Debug/Wex.app"
[ -d "$BUILD_APP" ] || BUILD_APP="$WT/macos/build/Debug/Lostty.app"
if [ ! -d "$BUILD_APP" ]; then
  echo "No Debug build in $WT/macos/build/Debug: run macos/build.nu first." >&2
  exit 1
fi

S="${TMPDIR%/}/wex-debug-window/$NAME"
R="$S/run"
A="$R/Wex-$NAME.app"
SOCK="$R/tmux/tmux-$(id -u)/lostty"
BID="com.lawliang.lostty.debug-$NAME"

mkdir -p "$R/home/Library/Application Support/Wex" "$R/tmux"
ditto "$BUILD_APP" "$A"

PLIST="$A/Contents/Info.plist"
ORIG_EXEC="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
cp "$A/Contents/MacOS/$ORIG_EXEC" "$A/Contents/MacOS/wex-$NAME"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleIdentifier $BID" \
  -c "Set :CFBundleName Wex-$NAME" \
  -c "Set :LosttyEdition orca" \
  -c "Set :CFBundleExecutable wex-$NAME" \
  "$PLIST"
codesign --force --deep -s - "$A" >/dev/null 2>&1

# Seed the existing RestartHandoff loader from window-snapshot.json if present.
if [ -f "$BUG_DIR/window-snapshot.json" ]; then
  python3 - "$BUG_DIR/window-snapshot.json" "$R/home/Library/Application Support/Wex/restart-$BID.json" <<'PY'
import json, sys, time
with open(sys.argv[1], "r", encoding="utf-8") as f:
    windows = json.load(f)
handoff = {
    "pid": 999999,
    "at": time.time(),
    "claude": {},
    "stayAwakeOn": False,
    "hookAgents": [],
    "windows": windows,
}
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(handoff, f)
PY
  echo "Seeded RestartHandoff from $BUG_DIR/window-snapshot.json"
fi

# Launch isolated test copy behind the owner's windows.
cd "$R/home"
env -i LLVM_PROFILE_FILE=/dev/null WEX_TEST_DOOR="$R/door" HOME="$R/home" CFFIXED_USER_HOME="$R/home" \
  CLAUDE_CONFIG_DIR="$R/home/.claude" ZDOTDIR="$R/home" TMUX_TMPDIR="$R/tmux" USER="$USER" LOGNAME="$LOGNAME" \
  SHELL=/bin/zsh TERM=xterm-256color PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 \
  "$A/Contents/MacOS/wex-$NAME" > "$R/app.log" 2>&1 &
APP_PID=$!
echo "$APP_PID" > "$S/pid"
echo "Launched test copy: pid=$APP_PID bundle=$BID"

# Wait for TestDoor FIFO to appear and windows to restore.
for _ in {1..40}; do
  [ -p "$R/door" ] && break
  sleep 0.25
done
sleep 3

send_door() {
  local cmd="$1"
  local n=0
  [ -f "$R/door.out" ] && n=$(wc -l < "$R/door.out" | tr -d ' ')
  print -r -- "$cmd" > "$R/door"
  for _ in {1..40}; do
    local cur=0
    [ -f "$R/door.out" ] && cur=$(wc -l < "$R/door.out" | tr -d ' ')
    [ "$cur" -gt "$n" ] && break
    sleep 0.05
  done
  tail -n 1 "$R/door.out" 2>/dev/null || true
}

# Replay clicks and drags from recorder.json.
if [ -f "$BUG_DIR/recorder.json" ]; then
  CMDS="$(python3 - "$BUG_DIR/recorder.json" <<'PY'
import json, math, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    rec = json.load(f)
entries = rec.get("entries", [])
drag_starts = []
for e in entries:
    d = (e.get("kind") or {}).get("drag", {}).get("_0")
    if d:
        drag_starts.append((e["uptime"] - d.get("duration", 0), d["startTopLeftPoint"]["x"], d["startTopLeftPoint"]["y"]))

last_t = None
def delay(t):
    global last_t
    if last_t is None:
        last_t = t
        return 0.0
    dt = min(max(0.0, t - last_t), 1.0)
    last_t = t
    return dt

for e in entries:
    k = e.get("kind") or {}
    c = (k.get("click") or {}).get("_0")
    if c and c.get("phase") == "down":
        pt = c["windowTopLeftPoint"]
        if any(abs(st - e["uptime"]) < 0.25 and math.hypot(sx - pt["x"], sy - pt["y"]) < 3.0 for st, sx, sy in drag_starts):
            continue
        dt = delay(e["uptime"])
        x, y = round(pt["x"]), round(pt["y"])
        cmd = f"click {x} {y} right" if c.get("button") == "right" else f"appclick {x} {y}"
        print(f"{dt:.3f}\t{cmd}")
        continue
    d = (k.get("drag") or {}).get("_0")
    if d:
        dt = delay(e["uptime"])
        sp, ep = d["startTopLeftPoint"], d["endTopLeftPoint"]
        print(f"{dt:.3f}\tdown {round(sp['x'])} {round(sp['y'])}")
        trail = d.get("trailTopLeft") or []
        for pt in trail[1:]:
            print(f"0.020\tdrag {round(pt['x'])} {round(pt['y'])}")
        print(f"0.020\tup {round(ep['x'])} {round(ep['y'])}")
        continue
    ke = (k.get("key") or {}).get("_0")
    if ke and not ke.get("isSecureInput"):
        dt = delay(e["uptime"])
        spec = "+".join((ke.get("modifiers") or []) + [ke["keyName"]])
        print(f"{dt:.3f}\tkey {spec}")
        continue
    st = (k.get("state") or {}).get("_0")
    if st and st.get("cause") == "timer":
        dt = delay(e["uptime"])
        if dt > 0:
            print(f"{dt:.3f}\twait {round(dt * 1000)}")
PY
)"
  while IFS=$'\t' read -r dt cmd; do
    [ -n "${cmd:-}" ] || continue
    if [ "${dt:-0}" != "0.000" ]; then
      python3 -c "import time; time.sleep(float('$dt'))"
    fi
    if [[ "$cmd" == wait\ * ]]; then
      echo "replay: $cmd (timer gap)"
      continue
    fi
    res="$(send_door "$cmd")"
    echo "replay: $cmd -> $res"
  done <<< "$CMDS"
fi

if $CAPTURE_AFTER; then
  OUT_ROOT="$BUG_DIR/replay-captures"
  mkdir -p "$OUT_ROOT"
  res="$(send_door "capture $OUT_ROOT")"
  echo "capture-after: $res"
  if [ -f "$OUT_ROOT/latest-capture.txt" ]; then
    echo "Post-replay capture: $(cat "$OUT_ROOT/latest-capture.txt")"
  fi
fi

if ! $KEEP; then
  osascript -e "tell application \"$A\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do
    kill -0 "$APP_PID" 2>/dev/null || break
    sleep 0.25
  done
  if [ -S "$SOCK" ]; then
    env -u TMUX tmux -S "$SOCK" kill-server 2>/dev/null || true
  fi
  Q="$WT/pending-deletions.md"
  grep -qF "$S" "$Q" 2>/dev/null || echo "| bug replay $NAME | \`rm -rf $S\` | Isolated test Wex copy, scratch home and tmux socket | Frees disk | None after replay finishes | yes |" >> "$Q"
  echo "Closed test copy cleanly (scratch folder queued in pending-deletions.md)."
else
  echo "Keeping test copy running (pid=$APP_PID). Stop it with: macos/debug-window/debug-window.sh $NAME quit"
fi
