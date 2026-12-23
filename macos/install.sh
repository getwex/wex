#!/bin/sh
# Builds Wex (ReleaseLocal) and installs /Applications/Wex.app.
#   macos/install.sh             Wex Beta, with Orca (this Mac runs the beta features)
#   macos/install.sh --stable    stable, what people download
#   macos/install.sh --previous  back to the build this one replaced
#   macos/install.sh --edition core  Wex Beta without Orca
#   macos/install.sh --edition <name>  another edition of Wex Beta (AGENTS.md → Editions);
#                                    on an edition/<name> branch the name is implied
# Wex was Lostty: the first install over /Applications/Lostty.app keeps it as
# the previous build and leaves Lostty.app as a link to Wex.app.
set -eu
cd "$(dirname "$0")/.."
# Wex's folder, or Lostty's while the app hasn't moved it yet (Wex moves it on
# its first launch, and only when the Wex one doesn't exist).
data_dir() { # wex-folder lostty-folder
  if [ -e "$1" ] || [ ! -e "$2" ]; then echo "$1"; else echo "$2"; fi
}
# A Wex or Lostty build running from /Applications.
running() { pgrep -xf '/Applications/(Wex|Lostty)\.app/Contents/MacOS/(wex|lostty)' >/dev/null; }
# Each install is recorded, for `wex +peers` and the next install: the
# worktree and commit it was built from, and how many files were
# uncommitted. The build it replaced keeps its record beside it.
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
RECORD="$(data_dir "$CONFIG/wex" "$CONFIG/lostty")/installed-build"

# --previous: back to the build this one replaced, then restart into it
# (or open it, when the current one isn't running).
if [ "${1:-}" = "--previous" ]; then
  # Before the first Wex install, the app is still Lostty.app.
  NAME=Wex; [ -d /Applications/Wex.app ] || NAME=Lostty
  PREV="/Applications/$NAME (previous).app"
  [ -d "$PREV" ] || { echo "No previous build to go back to." >&2; exit 1; }
  rm -rf "/Applications/$NAME (swap).app"
  mv "/Applications/$NAME.app" "/Applications/$NAME (swap).app"
  mv "$PREV" "/Applications/$NAME.app"
  mv "/Applications/$NAME (swap).app" "$PREV"
  if [ -f "$RECORD.previous" ]; then
    if [ -f "$RECORD" ]; then mv "$RECORD" "$RECORD.swap"; fi
    mv "$RECORD.previous" "$RECORD"
    if [ -f "$RECORD.swap" ]; then mv "$RECORD.swap" "$RECORD.previous"; fi
  fi
  if running; then
    # The raw event: compiling "restart to update" needs a dictionary that
    # has it, and the running Wex may be older.
    osascript -e 'tell application id "com.lawliang.lostty" to «event GhstRsUp»' \
      || echo "Swapped. Choose Restart to Update in Wex's menu bar."
  else
    open "/Applications/$NAME.app"
  fi
  echo "Back on the previous build."
  exit 0
fi
# The beta by default: this Mac runs the beta features (CONTRIBUTING.md →
# Stable and beta). --stable builds what people download.
CHANNEL=beta
EDITION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --stable) CHANNEL=stable; shift ;;
    --edition) [ $# -ge 2 ] || { echo "--edition needs a name, such as --edition orca." >&2; exit 1; }
      EDITION=$2; shift 2 ;;
    *) echo "Unknown option $1." >&2; exit 1 ;;
  esac
done
# Which edition this is (AGENTS.md → Editions): Core, or Core with one
# harness on an edition/<name> branch. A branch built on an edition is that
# edition, so a worktree branched from edition/orca can't install as Core.
BRANCH=$(git branch --show-current)
case "$BRANCH" in edition/*) [ -n "$EDITION" ] || EDITION=${BRANCH#edition/} ;; esac
# Orca's code is in main, so the beta is the Orca edition unless told otherwise.
[ -n "$EDITION" ] || { [ "$CHANNEL" = beta ] && EDITION=orca || EDITION=core; }
case "$EDITION" in *[!a-z0-9-]* | -*)
  echo "An edition's name is lowercase letters, digits and dashes, like its branch: edition/$EDITION." >&2; exit 1 ;;
esac
for REF in $(git for-each-ref --format='%(refname:short)' refs/heads/edition/); do
  NAME=${REF#edition/}
  [ "$NAME" = "$EDITION" ] && continue
  if git merge-base --is-ancestor "$REF" HEAD && ! git merge-base --is-ancestor "$REF" main; then
    echo "This branch has $REF's work, so it's the $NAME edition: run install.sh --edition $NAME." >&2; exit 1
  fi
done
if [ "$EDITION" != core ]; then
  [ "$CHANNEL" = beta ] || { echo "Editions are Wex Beta only; drop --stable." >&2; exit 1; }
  # Orca lives in main; any other edition needs its branch under this one.
  [ "$EDITION" = orca ] || { git rev-parse -q --verify "refs/heads/edition/$EDITION" >/dev/null && git merge-base --is-ancestor "edition/$EDITION" HEAD; } \
    || { echo "There's no edition/$EDITION branch under this one. Start an edition from main: git branch edition/$EDITION main" >&2; exit 1; }
fi
if [ "$CHANNEL" = beta ]; then
  set -- LOSTTY_CHANNEL=beta LOSTTY_EDITION="$EDITION" "INFOPLIST_KEY_CFBundleDisplayName=Wex Beta"
else
  set --
fi
# A build made in another worktree can have work this one doesn't: commits
# this branch lacks, or changes never committed. Installing over it drops
# that work from the app, so say so (`wex +peers` shows who has it).
ROOT=$(git rev-parse --show-toplevel)
UNCOMMITTED=$({ git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u | wc -l | tr -d ' ')
WARNING=""
if [ -f "$RECORD" ]; then
  OLD_TREE=$(sed -n 's/^worktree=//p' "$RECORD")
  OLD_COMMIT=$(sed -n 's/^commit=//p' "$RECORD")
  OLD_UNCOMMITTED=$(sed -n 's/^uncommitted=//p' "$RECORD")
  if [ "$OLD_TREE" != "$ROOT" ]; then
    if [ "${OLD_UNCOMMITTED:-0}" != 0 ] || ! git merge-base --is-ancestor "$OLD_COMMIT" HEAD 2>/dev/null; then
      WARNING="Warning: the build this replaces was made in $(basename "$OLD_TREE") and has work this worktree doesn't (${OLD_UNCOMMITTED:-0} files uncommitted there). Check with its terminal (wex +peers); install.sh --previous puts it back."
      echo "$WARNING" >&2
    fi
  fi
fi
# A Mac that dozes off mid-build takes many times as long.
caffeinate -i -w $$ &
mkdir -p macos/build
# What this install holds, for the Installer card's "Installing" column:
# there only while it runs.
INSTALLING="$ROOT/macos/build/installing"
trap 'rm -f "$INSTALLING"' EXIT
printf 'pid=%s\ncommit=%s\nat=%s\n' "$$" "$(git rev-parse HEAD)" "$(date +%s)" > "$INSTALLING"
macos/engine.sh --release
# The commit goes in the app, so the What's New card knows each build.
COMMIT=$(git rev-parse --short HEAD)
# The scheme turns code coverage on for every build. An instrumented Wex
# drops a default.profraw wherever its Claude hooks run, so switch it off.
# Only this Mac's own chip: the app for the other one takes as long again.
# Downloads (macos/release.sh) have both. And in a work folder of its own:
# sharing one with Debug builds, each made the other recompile every package.
env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  xcodebuild -project macos/Lostty.xcodeproj -scheme Lostty -configuration ReleaseLocal \
  SYMROOT="$PWD/macos/build" OBJROOT="$PWD/macos/build/install-work" ARCHS="$(uname -m)" ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO \
  LOSTTY_BUILD_COMMIT="$COMMIT" "$@" build > macos/build/last-install.log 2>&1 || true
grep -q "\*\* BUILD SUCCEEDED \*\*" macos/build/last-install.log || {
  tail -20 macos/build/last-install.log
  echo "Build failed; see macos/build/last-install.log" >&2
  exit 1
}
APP="macos/build/ReleaseLocal/Wex.app"
# The installed build: Lostty.app until the first Wex install.
INSTALLED=/Applications/Wex.app
[ -d "$INSTALLED" ] || INSTALLED=/Applications/Lostty.app
WANT=""; [ "$CHANNEL" = beta ] && WANT=beta
[ "$(/usr/libexec/PlistBuddy -c 'Print :LosttyChannel' "$APP/Contents/Info.plist")" = "$WANT" ] || {
  echo "The build isn't the $CHANNEL channel; see macos/build/last-install.log" >&2
  exit 1
}
if [ "$CHANNEL" = beta ]; then
  [ "$(/usr/libexec/PlistBuddy -c 'Print :LosttyEdition' "$APP/Contents/Info.plist")" = "$EDITION" ] || {
    echo "The build isn't the $EDITION edition; see macos/build/last-install.log" >&2
    exit 1
  }
fi
# What's new since the build this replaces, for the What's New card when
# WhatsNew.md hasn't changed: its commits (none on a first install). Before
# signing: a file added to the app after would break its signature.
PREV=$(/usr/libexec/PlistBuddy -c 'Print :LosttyBuildCommit' "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)
HISTORY="$APP/Contents/Resources/BuildHistory.md"
OLD_HISTORY="$INSTALLED/Contents/Resources/BuildHistory.md"
rm -f "$APP/Contents/Resources/BuildNotes.md" "$HISTORY"
# A branch whose commits were made again (a rebase) has the old build's titles
# under new commits: those aren't new.
new_changes() {
  { git log --no-merges --format=%s "HEAD..$PREV"; echo "=="; git log --no-merges --format=%s "$PREV..HEAD"; } \
    | awk '!new && $0 == "==" { new = 1; next } !new { old[$0]; next } !($0 in old)'
}
if [ -n "$PREV" ] && [ "$PREV" != "$COMMIT" ] && git cat-file -e "$PREV^{commit}" 2>/dev/null; then
  new_changes | python3 -I macos/release_helper.py notes > "$APP/Contents/Resources/BuildNotes.md"
  # And every build before it, so a Wex several installs behind can list all
  # that Restart to Update brings.
  new_changes | python3 -I macos/release_helper.py history --commit "$COMMIT" --replaces "$PREV" --previous "$OLD_HISTORY" > "$HISTORY"
elif [ "$PREV" = "$COMMIT" ] && [ -f "$OLD_HISTORY" ]; then
  cp "$OLD_HISTORY" "$HISTORY"
else
  python3 -I macos/release_helper.py history --commit "$COMMIT" < /dev/null > "$HISTORY"
fi
if [ -e "$APP" ] && codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  echo "$APP is already signed by the build; not re-signing."
else
  echo "$APP is unsigned or invalid; ad-hoc signing (preserving entitlements/flags)."
  codesign --force --sign - --preserve-metadata=entitlements,flags "$APP"
fi
# A signature that stays the same from build to build: Location (the
# hotspot switch) and Wex's keychain items follow it, and an ad-hoc one
# changes every build, so each update would lose them.
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)
if [ -n "$IDENTITY" ]; then
  echo "Signing as $IDENTITY."
  codesign --force --deep --timestamp=none --sign "$IDENTITY" --preserve-metadata=entitlements,flags "$APP"
  codesign --verify --deep --strict "$APP"
fi
# Every beta edition installed here is kept in the library, so the menu
# bar's Edition submenu can switch back without a build. The build being
# replaced goes in first when the library has no copy of its edition: the
# Core installed before editions existed is how the library starts.
LIBRARY="$(data_dir "$HOME/Library/Application Support/Wex" "$HOME/Library/Application Support/Lostty")/Editions"
mkdir -p "$LIBRARY"
keep_edition() { # app name
  rm -rf "$LIBRARY/$2 (copying).app"
  cp -R "$1" "$LIBRARY/$2 (copying).app"
  rm -rf "$LIBRARY/$2.app"
  mv "$LIBRARY/$2 (copying).app" "$LIBRARY/$2.app"
}
OLD_INFO="$INSTALLED/Contents/Info.plist"
if [ -f "$OLD_INFO" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :LosttyChannel' "$OLD_INFO" 2>/dev/null)" = beta ]; then
  OLD_EDITION=$(/usr/libexec/PlistBuddy -c 'Print :LosttyEdition' "$OLD_INFO" 2>/dev/null || true)
  case "$OLD_EDITION" in "" | *[!a-z0-9-]* | -*) OLD_EDITION=core ;; esac
  [ -d "$LIBRARY/$OLD_EDITION.app" ] || keep_edition "$INSTALLED" "$OLD_EDITION"
fi
[ "$CHANNEL" = beta ] && keep_edition "$APP" "$EDITION"
# Keep the build being replaced: the menu bar's Go Back to Previous Build,
# or `install.sh --previous` when the new one won't start. Lostty's previous
# build goes too: Wex keeps one, under its own name.
rm -rf "/Applications/Wex (previous).app" "/Applications/Lostty (previous).app" "/Applications/Ghostty Skins.app"
# Copied aside, then renamed into place in one step: a Wex checking for
# a new build never sees half of one.
rm -rf "/Applications/Wex (installing).app"
cp -R "$APP" "/Applications/Wex (installing).app"
CUTOVER=0
if [ -d /Applications/Wex.app ]; then
  mv /Applications/Wex.app "/Applications/Wex (previous).app"
  mv "/Applications/Wex (installing).app" /Applications/Wex.app
elif [ -d /Applications/Lostty.app ] && [ ! -L /Applications/Lostty.app ]; then
  # The first Wex install: Lostty.app is the previous build, and its path
  # links to Wex.app, so the Lostty still running finds the new build
  # (Restart to Update) and its terminals' $LOSTTY_BIN still runs.
  CUTOVER=1
  mv "/Applications/Wex (installing).app" /Applications/Wex.app
  mv /Applications/Lostty.app "/Applications/Wex (previous).app"
  ln -s Wex.app /Applications/Lostty.app
else
  mv "/Applications/Wex (installing).app" /Applications/Wex.app
fi
# The Dock caches icons by path, so a new icon at the same path stays stale
# until LaunchServices re-reads the bundle.
touch /Applications/Wex.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Wex.app
mkdir -p "$(dirname "$RECORD")"
if [ -f "$RECORD" ]; then mv "$RECORD" "$RECORD.previous"; fi
cat > "$RECORD" <<RECORD
worktree=$ROOT
branch=$(git branch --show-current)
commit=$(git rev-parse HEAD)
uncommitted=$UNCOMMITTED
channel=$CHANNEL
edition=$EDITION
at=$(date '+%Y-%m-%d %H:%M')
RECORD
if [ "$CHANNEL" = stable ]; then echo "Installed /Applications/Wex.app (stable)"
elif [ "$EDITION" = core ]; then echo "Installed /Applications/Wex.app (Wex Beta)"
else echo "Installed /Applications/Wex.app (Wex Beta, $EDITION edition). Back to Core: menu bar → Edition → Core."; fi
if [ "$CUTOVER" = 1 ]; then
  echo "Lostty is now Wex. The Lostty build is kept as the previous one; /Applications/Lostty.app links to Wex.app."
fi
echo "Switch with Wex's menu bar → Restart to Update (keeps your terminals)."
echo "Don't Quit Wex to update: Quit ends every terminal session."
if [ -n "$WARNING" ]; then echo "$WARNING" >&2; fi
# Whose work just went in: each branch merged since the build this replaced. The
# Installer tells its terminal, which then concludes the work (the wex-installer
# skill → Report back).
if [ -n "$PREV" ] && git cat-file -e "$PREV^{commit}" 2>/dev/null; then
  git log --first-parent --merges --format='%H %P %s' "$PREV..HEAD" \
    | sed -n "s/^\([0-9a-f]*\) [0-9a-f]* \([0-9a-f]*\) Merge branch '\([^']*\)' into .*/\1 \2 \3/p" \
    | while read -r MERGE TIP FROM; do
      [ "$FROM" != main ] || continue
      WHAT=$(git log --no-merges --format=%s "$MERGE^1..$TIP" --not "$PREV" | python3 -I macos/release_helper.py notes)
      [ -n "$WHAT" ] || continue
      WHERE=$(git worktree list --porcelain | awk -v b="branch refs/heads/$FROM" '/^worktree /{ w = substr($0, 10) } $0 == b { print w }')
      printf 'Report back: %s at %s, from %s\n%s\n' "$FROM" "$(git rev-parse --short "$TIP")" "${WHERE:-a terminal that has moved on from that branch}" "$WHAT"
    done
fi
# The terminal that installs is the Installer: its card shows the install
# queue without anyone naming the job. `wex +job Feature` undoes it.
JOB_BIN=${WEX_BIN:-${LOSTTY_BIN:-}}
if [ -n "${WEX_SURFACE:-${LOSTTY_SURFACE:-}}" ] && [ -x "$JOB_BIN" ]; then "$JOB_BIN" +job Installer || true; fi
