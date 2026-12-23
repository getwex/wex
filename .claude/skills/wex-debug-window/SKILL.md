---
name: wex-debug-window
description: Checks a Wex Mac app change in a debug window, your worktree's Debug Wex running in the background behind the owner's windows, before you say it works. You click, type and screenshot it through its test door, and it never takes the owner's screen, pointer or keyboard, so there's no need to ask first. Use before reporting that a Mac change works, before handing a branch to the installer, and when asked to verify, check, reproduce or screenshot something in the real app.
---

# Check it in a debug window

Tests prove the rules. A debug window proves the app: the real views, drawn by the real build. A hand-off
to the installer says what you saw there.

It needs no asking: it opens behind the owner's windows, draws while covered, takes input only through its
own door, and has its own home and tmux. The installed Wex and its sessions are never touched.

## Steps

1. **Build** this worktree's Debug app, one build at a time (the Mac monitor queues extras):

       cd macos && xcodebuild -project Lostty.xcodeproj -scheme Lostty -configuration Debug SYMROOT="$PWD/build" build

2. **Open it**, named for the check: `macos/debug-window/debug-window.sh titles start`. Add `--sample` for a
   canvas of sample cards, zones and agents.
3. **Drive it.** The door feeds its window. Points count from the window's top-left at 1x, as in a
   screenshot: `door click 300 40`, `door type hello`, `door key return`, `door key cmd+k`,
   `door scroll X Y 3`, `door move X Y` (hover), `door areas X Y` (what's under a point). `door clicks 2` makes the presses after it a double click's
   second (`door clicks 1` to go back). Shells and agents:
   `debug-window.sh titles tmux send-keys -t <session> '…' Enter`. A Wex restart: `restart`.
   Nothing it opens reaches the owner's screen: a menu a click opens is held, not shown (`door menu`
   lists it, `ax press "<item>"` presses one, `door key escape` closes it); notices it posts and apps
   it would open stay put, listed by `door notices` and `door opened`.
4. **Look.** `debug-window.sh titles shot /path/out.png`, then read the picture. Check the test happened:
   the click landed on what you meant, and the text you typed is there.
5. **Close it**: `debug-window.sh titles clean` quits it, ends its tmux server and queues its folder for
   deletion in pending-deletions.md. Never `rm -rf` it yourself: after `wex +feature done`, Wex asks the
   owner to delete the folders of the debug windows this terminal opened, and takes them off that list.

## Then

Say what you saw, with the screenshot, in your reply and in the hand-off's `Checked:` line.

## Don't

- Don't open the Debug app any other way, and don't set `WEX_FRONT=1`: it would come in front of the owner.
- Don't run `wex` commands from your own shell to drive it: they reach the installed Wex. Type them into
  the debug window's own terminals.
- Don't use the shared `tmux -L lostty`, and never `kill-server` without `-S` and the window's socket.
