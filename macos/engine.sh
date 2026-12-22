#!/bin/sh
# Puts the terminal engine (macos/GhosttyKit.xcframework and zig-out) in this
# worktree, reusing a finished one from any worktree built from the same files.
#   macos/engine.sh             a Debug engine, for macos/build.nu
#   macos/engine.sh --release   the optimized one installs use
#
# Finished engines are kept in ~/Library/Caches/Wex/engines, named by a key
# of everything that goes into one, uncommitted changes included. Only files
# known to stay out of the engine are left out of the key (NOT_ENGINE), so a
# mistake there costs a build rather than reusing the wrong engine. Nothing here is
# precious: deleting that folder only means the next build starts over.
set -eu
cd "$(dirname "$0")/.."
OPTIMIZE=Debug
case "${1:-}" in
  "") ;;
  --release) OPTIMIZE=ReleaseFast ;;
  *) echo "Unknown option $1." >&2; exit 1 ;;
esac
# Lostty's cache folder until the Wex app has moved it to Wex's.
CACHES="$HOME/Library/Caches/Wex"
[ -e "$CACHES" ] || [ ! -e "$HOME/Library/Caches/Lostty" ] || CACHES="$HOME/Library/Caches/Lostty"
STORE="${WEX_ENGINES:-${LOSTTY_ENGINES:-$CACHES/engines}}"
# About 550 MB each.
KEEP=${WEX_ENGINES_KEEP:-${LOSTTY_ENGINES_KEEP:-6}}
# Zig never clears its own cache, which gains up to 1.5 GB a build. Past this
# many GB it goes before the next build, which then takes a few minutes.
CACHE_MAX_GB=${WEX_ZIG_CACHE_MAX_GB:-${LOSTTY_ZIG_CACHE_MAX_GB:-10}}
KIT=macos/GhosttyKit.xcframework
# Inside the xcframework, which a plain `zig build` replaces whole: an engine
# built that way has no mark, so it's never taken for one made here.
MARK="$KIT/.lostty-engine"
ZIG_HOME=$(brew --prefix zig@0.15 2>/dev/null || true)
if [ -d "$ZIG_HOME/bin" ]; then PATH="$ZIG_HOME/bin:$PATH"; export PATH; fi

WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
trap 'exit 130' INT TERM

# What in this folder never goes into an engine. Anything else, new folders
# included, counts as the engine's.
NOT_ENGINE='macos|docs|design-handoff|website|flatpak|snap|[.]agents|[.]claude|[.]github|[^/]*[.]md'
# The engine's files as they are on disk, as git's tree of their contents.
# Made in a copy of the index and an object folder of its own, so the
# repo's stay as they were.
sources() {
  rm -rf "${WORK:?}/git"
  mkdir -p "$WORK/git/objects"
  OBJECTS=$(git rev-parse --path-format=absolute --git-path objects) &&
    cp "$(git rev-parse --path-format=absolute --git-path index)" "$WORK/git/index" &&
    GIT_INDEX_FILE="$WORK/git/index" GIT_OBJECT_DIRECTORY="$WORK/git/objects" \
      GIT_ALTERNATE_OBJECT_DIRECTORIES="$OBJECTS" \
      sh -c 'git add -A -- . ":(exclude)macos" ":(exclude).claude" && git ls-tree "$(git write-tree)"' > "$WORK/tree" &&
    grep -vE "	($NOT_ENGINE)\$" "$WORK/tree"
}
# The version names no commit, which would make every commit a new engine:
# the app has its own (LosttyBuildCommit).
VERSION="$(sed -n 's/^ *\.version = "\(.*\)",$/\1/p' build.zig.zon)-dev"
TOOLS=$(zig version; xcodebuild -version; uname -m)
key() { TREE=$(sources) && printf '%s\n' "1" "$TREE" "$OPTIMIZE" "$VERSION" "$TOOLS" | shasum -a 256 | cut -c1-32; }
KEY=$(key) || KEY=""
[ -n "$KEY" ] || { echo "Couldn't read the engine's files from git." >&2; exit 1; }

in_place() { [ -d zig-out/share ] && [ "$(cat "$MARK" 2>/dev/null)" = "$KEY" ]; }
# Copies are APFS clones: they take no space of their own, and changing one
# leaves the other as it was. Times are kept, so Xcode sees nothing new.
take() {
  [ -f "$STORE/$KEY/complete" ] || return 1
  rm -rf zig-out.taking macos/GhosttyKit.taking
  if cp -c -R -p "$STORE/$KEY/zig-out" zig-out.taking 2>/dev/null &&
    cp -c -R -p "$STORE/$KEY/GhosttyKit.xcframework" macos/GhosttyKit.taking 2>/dev/null; then
    rm -rf zig-out "$KIT"
    mv zig-out.taking zig-out
    mv macos/GhosttyKit.taking "$KIT"
    touch "$STORE/$KEY"
    return 0
  fi
  rm -rf zig-out.taking macos/GhosttyKit.taking
  return 1
}

if in_place; then echo "Engine: already here, unchanged."; exit 0; fi
if take; then echo "Engine: reused a finished one."; exit 0; fi

# One build at a time: two at once run this Mac out of memory, and the second
# is often the same engine.
mkdir -p "$STORE"
exec 9> "$STORE/lock"
if ! lockf -s -t 0 9; then
  echo "Engine: another worktree is building one; waiting for it…"
  lockf 9
  if take; then echo "Engine: reused the one it built."; exit 0; fi
fi

if [ -d .zig-cache ] && [ "$(du -sk .zig-cache | cut -f1)" -gt $((CACHE_MAX_GB * 1048576)) ]; then
  echo "Engine: clearing .zig-cache, over $CACHE_MAX_GB GB of old builds."
  rm -rf .zig-cache
fi
echo "Engine: building ($OPTIMIZE)…"
# Into an empty zig-out, so a file an older engine left isn't kept with this
# one; a failed build puts the old one back.
rm -rf zig-out.old
if [ -d zig-out ]; then mv zig-out zig-out.old; fi
if ! zig build -Demit-macos-app=false -Doptimize="$OPTIMIZE" -Dversion-string="$VERSION" 9>&-; then
  rm -rf zig-out
  if [ -d zig-out.old ]; then mv zig-out.old zig-out; fi
  echo "The engine build failed." >&2
  exit 1
fi
rm -rf zig-out.old
# Files changed while it built: it's some mix of the two, so it goes unmarked.
if [ "$(key)" != "$KEY" ]; then
  echo "Engine: built, but its files changed meanwhile, so it isn't kept for reuse."
  exit 0
fi
echo "$KEY" > "$MARK"

# Keep it, when there's room to: it's a help, never a reason to fail.
rm -rf "$STORE"/*.saving
if mkdir "$STORE/$KEY.saving" && cp -c -R -p zig-out "$STORE/$KEY.saving/zig-out" 2>/dev/null &&
  cp -c -R -p "$KIT" "$STORE/$KEY.saving/GhosttyKit.xcframework" 2>/dev/null &&
  touch "$STORE/$KEY.saving/complete"; then
  rm -rf "${STORE:?}/$KEY"
  mv "$STORE/$KEY.saving" "$STORE/$KEY"
  # The least recently used go past KEEP.
  # shellcheck disable=SC2012 # names are keys made above
  ls -1td "$STORE"/*/ | tail -n +$((KEEP + 1)) | while IFS= read -r OLD; do rm -rf "${OLD:?}"; done
else
  rm -rf "$STORE/$KEY.saving"
  echo "Engine: built, but couldn't keep it for reuse." >&2
fi
echo "Engine: built."
