#!/bin/zsh
# A debug window: this worktree's Debug Wex, run in the background. It has its own bundle id, home, tmux
# server and test door (TestDoor.swift), so it stays behind the owner's windows, never takes their pointer
# or keyboard, and shares nothing with the installed Wex. See .claude/skills/wex-debug-window/SKILL.md.
#   debug-window.sh <name> start [--sample]  opens macos/build/Debug/Wex.app of this worktree (build it first);
#                                            --sample fills its canvas with the wex artifact's sample cards
#   debug-window.sh <name> restart           quits it and opens it again on the same home: a Wex restart
#   debug-window.sh <name> door <command>    input fed to its own window: move, click, drag, scroll, key, type;
#                                            `door menu` lists the items of a menu a click opened (held by the
#                                            door, never on screen), `ax press <item>` presses one
#   debug-window.sh <name> shot <out.png> [title]  a screenshot of its window, or the one titled so, covered or not
#                                            `door settings` opens Settings behind everything and sends the door's
#                                            input there; `door canvas` sends it back
#   debug-window.sh <name> tmux <args...>    its own tmux server, never the shared `tmux -L lostty`
#   debug-window.sh <name> ax <args...> | pid | front | quit | clean
# Never touches /Applications/Wex.app. Never deletes: `clean` queues its folder in pending-deletions.md,
# and after `wex +feature done` in the terminal that opened it, Wex asks the owner to delete it.
NAME=${1:?give the window a name}; CMD=${2:?give a command}; shift 2
D=${0:A:h}
WT=$(git -C $D rev-parse --show-toplevel)
S=${TMPDIR%/}/wex-debug-window/$NAME
R=$S/run
A=$R/Wex-$NAME.app
# tmux's socket lives under a short folder: under $TMPDIR (/private/var/folders/…) its path passes the
# 104-byte limit for sockets, tmux can't start, and the window gets no terminals.
T=/private/tmp/wex-dw-$(id -u)/$NAME
SOCK=$T/tmux-$(id -u)/lostty
BID=com.lawliang.lostty.debug-$NAME
mkdir -p $S
[ -x $S/../ax ] || swiftc -O $D/ax.swift -o $S/../ax 2>/dev/null

launch() {
  cd $R/home
  rm -f $R/door.out
  # login(1) gives each terminal the owner's real HOME back; this puts the copy's own in its place.
  grep -qs '^export HOME=' .zshenv || print -r -- "export HOME=${(q)R}/home" >> .zshenv
  # LLVM_PROFILE_FILE: Debug builds have coverage on; without it each terminal writes a default.profraw.
  env -i LLVM_PROFILE_FILE=/dev/null WEX_TEST_DOOR=$R/door HOME=$R/home CFFIXED_USER_HOME=$R/home XDG_CACHE_HOME=$R/home/.cache \
    CLAUDE_CONFIG_DIR=$R/home/.claude ZDOTDIR=$R/home TMUX_TMPDIR=$T USER=$USER LOGNAME=$LOGNAME \
    SHELL=/bin/zsh TERM=xterm-256color PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin LANG=en_US.UTF-8 \
    $A/Contents/MacOS/wex-$NAME > $R/app.log 2>&1 &
  echo $! > $S/pid
  sleep 5
  echo "open: pid $(cat $S/pid), $BID"
}

quit_app() {
  local pid=$(cat $S/pid 2>/dev/null)
  [ -n "$pid" ] || return 0
  osascript -e "tell application \"$A\" to quit" >/dev/null 2>&1 &
  # Running agents make it ask before quitting: answer by AX, by pid.
  for i in {1..20}; do kill -0 $pid 2>/dev/null || break; $S/../ax $pid press 'Close Wex' >/dev/null 2>&1; sleep 0.5; done
  kill -0 $pid 2>/dev/null && echo "STILL RUNNING $pid" || echo "quit $pid"
  : > $S/pid
}

case "$CMD" in
start)
  [ -s $S/pid ] && kill -0 $(cat $S/pid) 2>/dev/null && { echo "already open: $(cat $S/pid)"; exit 1; }
  B=$WT/macos/build/Debug/Wex.app; [ -d $B ] || B=$WT/macos/build/Debug/Lostty.app
  [ -d $B ] || { echo "no Debug build in $WT/macos/build/Debug: build it first"; exit 1; }
  # Whose it is: `wex +feature done` in that terminal quits it, and Wex asks to delete its folders.
  print -r -- "${WEX_SURFACE:-$LOSTTY_SURFACE}" > $S/opener; print -r -- "$D/debug-window.sh" > $S/script
  mkdir -p $R/home $T && ditto $B $A || exit 1
  P=$A/Contents/Info.plist
  cp $A/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" $P) $A/Contents/MacOS/wex-$NAME
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BID" -c "Set :CFBundleName Wex-$NAME" \
    -c "Set :LosttyEdition orca" -c "Set :CFBundleExecutable wex-$NAME" $P
  codesign --force --deep -s - $A >/dev/null 2>&1 || { echo "sign failed"; exit 1; }
  if [ "$1" = --sample ]; then
    WEX_SHOT_DELAY=0 WEX_BIN=$A/Contents/MacOS/wex-$NAME \
      python3 -I $D/fixture.py $R/home $BID || exit 1
  fi
  launch;;
restart) quit_app; launch;;
pid) cat $S/pid;;
shot) python3 -I $D/shot.py $(cat $S/pid) "$@";;
ax)
  # A menu the app pops up is held by the door, never shown: `ax press` presses its item first.
  if [ "$1" = press ] && [ $# -eq 2 ]; then
    [ "$($0 $NAME door menu "$2")" = "ok menu $2" ] && { echo pressed; exit 0; }
  fi
  $S/../ax $(cat $S/pid) "$@";;
door)
  [ -p "$R/door" ] || { echo "no test door for $NAME: start the debug window first" >&2; exit 1; }
  n=$(cat $R/door.out 2>/dev/null | wc -l); print -r -- "$*" > $R/door
  for i in {1..40}; do [ "$(cat $R/door.out 2>/dev/null | wc -l)" -gt $n ] && break; sleep 0.05; done
  tail -1 $R/door.out 2>/dev/null;;
front) python3 -I $D/front.py $(cat $S/pid);;
tmux) env -u TMUX tmux -S $SOCK "$@";;
quit) quit_app; [ -S $SOCK ] && env -u TMUX tmux -S $SOCK kill-server 2>/dev/null; true;;
clean)
  $0 $NAME quit
  Q=$WT/pending-deletions.md
  grep -qF "$S" $Q 2>/dev/null || echo "| debug window $NAME | \`rm -rf $S $T\` | Its app copy, scratch home and tmux socket | Frees disk | None: nothing in it is used after the check | yes |" >> $Q
  tmux -L lostty ls -F '#{session_name} #{pane_current_path}' 2>/dev/null | grep -F "$S" && echo "LEFTOVER SESSIONS in the shared server" || echo "clean";;
*) echo "debug-window.sh <name> start [--sample]|restart|door|shot|tmux|ax|pid|front|quit|clean";;
esac
