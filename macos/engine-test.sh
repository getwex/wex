#!/bin/sh
# Tests macos/engine.sh in throwaway repos with a pretend zig: when it
# builds, when it reuses, and that it never takes the wrong engine.
# Usage: macos/engine-test.sh
set -eu
SCRIPT="$(cd "$(dirname "$0")" && pwd)/engine.sh"
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
export WEX_ENGINES="$WORK/engines" BUILDS="$WORK/builds"
mkdir -p "$WORK/bin"
: > "$BUILDS"
printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/brew"
printf '#!/bin/sh\necho "Xcode 1"\n' > "$WORK/bin/xcodebuild"
cat > "$WORK/bin/zig" <<'ZIG'
#!/bin/sh
[ "$1" = version ] && { echo 0.15; exit 0; }
[ ! -f fail ] || exit 1
echo "$*" >> "$BUILDS"
[ -z "${SLOW:-}" ] || sleep "$SLOW"
[ ! -f change-while-building ] || echo changed >> src/a.zig
rm -rf macos/GhosttyKit.xcframework
mkdir -p macos/GhosttyKit.xcframework zig-out/share .zig-cache
cat src/*.zig > macos/GhosttyKit.xcframework/lib
echo "$*" > zig-out/share/args
ZIG
chmod +x "$WORK/bin/"*
PATH="$WORK/bin:$PATH"
export PATH

repo() {
  mkdir -p "$WORK/$1/src" "$WORK/$1/macos" "$WORK/$1/docs"
  cd "$WORK/$1"
  cp "$SCRIPT" macos/engine.sh
  printf '.{\n    .version = "1.2.3",\n}\n' > build.zig.zon
  printf 'zig-out\nzig-out.*\n.zig-cache\nmacos/GhosttyKit.*\n' > .gitignore
  echo one > src/a.zig
  git init -q . && git add -A && git -c user.name=t -c user.email=t@t commit -q -m "$1"
}
builds() { wc -l < "$BUILDS" | tr -d ' '; }
ok() { # what, builds so far, engine's contents
  [ "$(builds)" = "$2" ] || { echo "FAIL: $1: $(builds) builds, not $2" >&2; exit 1; }
  [ "$(cat macos/GhosttyKit.xcframework/lib)" = "$3" ] || { echo "FAIL: $1: wrong engine" >&2; exit 1; }
  echo "ok: $1"
}
engine() { macos/engine.sh "$@" > "$WORK/out" 2>&1; }

repo a
engine; ok "the first time, it builds" 1 one
engine; ok "unchanged, it doesn't" 1 one
echo note > docs/x; echo app > macos/App.swift; echo readme > README.md
git add -A; git -c user.name=t -c user.email=t@t commit -q -m app
engine; ok "a commit to the app or docs doesn't rebuild it" 1 one
repo b
engine; ok "another worktree with the same files reuses it" 1 one
echo two > src/a.zig
engine; ok "an uncommitted change rebuilds it" 2 two
echo new > src/b.zig
engine; ok "so does a new file git doesn't know yet" 3 "two
new"
rm src/b.zig; echo one > src/a.zig
engine; ok "undoing both reuses the first" 3 one
chmod +x src/a.zig
engine; ok "a file made runnable rebuilds it" 4 one
chmod -x src/a.zig
mkdir vendor; echo lib > vendor/x
engine; ok "a folder it has never seen counts" 5 one
rm -r vendor
engine --release; ok "the optimized engine is its own" 6 one
engine; ok "and Debug is still there" 6 one
git status --short | grep -q . && { echo "FAIL: git status changed" >&2; exit 1; }

# A plain zig build leaves an engine with no mark: never taken for this one.
zig build plain; echo plain > macos/GhosttyKit.xcframework/lib
engine; ok "an engine built by hand is replaced" 7 one

echo three > src/a.zig; touch change-while-building
engine; grep -q "isn't kept" "$WORK/out" || { echo "FAIL: kept an engine whose files changed" >&2; exit 1; }
rm change-while-building
echo three > src/a.zig
engine; ok "files changed while building: it builds again" 9 three

echo four > src/a.zig; touch fail; echo fail >> .git/info/exclude
engine && { echo "FAIL: a failed build passed" >&2; exit 1; }
[ -f zig-out/share/args ] || { echo "FAIL: a failed build lost zig-out" >&2; exit 1; }
echo "ok: a failed build fails, and keeps the last one"
rm fail

# Two worktrees want the same new engine at once: one builds, one waits.
cd "$WORK/a"; echo four > src/a.zig
(SLOW=2 macos/engine.sh > "$WORK/first" 2>&1) &
sleep 1
cd "$WORK/b"; engine
wait
ok "two at once build it once" 10 four

for N in 5 6 7 8; do echo "$N" > src/a.zig; WEX_ENGINES_KEEP=3 engine; done
[ "$(find "$WEX_ENGINES" -name complete | wc -l | tr -d ' ')" = 3 ] || { echo "FAIL: kept too many" >&2; exit 1; }
echo "ok: only the newest are kept"
mkdir -p .zig-cache; echo old > .zig-cache/old; echo 9 > src/a.zig
LOSTTY_ZIG_CACHE_MAX_GB=-1 engine # Lostty's name still works
[ ! -f .zig-cache/old ] || { echo "FAIL: .zig-cache kept" >&2; exit 1; }
echo "ok: an overgrown .zig-cache goes"
echo PASS
