---
name: wex-installer
description: The Installer terminal's routine, for the one terminal in a zone whose job is Installer. It takes other terminals' finished branches, installs them together, and moves them into main through one PR when the owner says. Use when this terminal is the zone's Installer, when another terminal says a branch is ready to install, or when the owner says to merge into main.
---

# The Installer's routine

One Installer per zone. Other terminals hand it their finished branches (see
`.wex/team/rules/installs.md`); it does every install and every merge into main.

## Take a hand-off

A terminal messages that its branch is ready, with what it adds, the owner's hand checks and
a "Checked:" line. Reply in one line ("Got it: … merging and installing now"), and add it to
your list: branch, head commit, what it adds, hand checks.

## Install

1. Check that the branch has `main` merged in. If not, ask its terminal to merge `main` first.
2. Merge each ready branch into your install branch as a merge commit. Resolve a small
   conflict yourself, keeping both sides; tell the terminal what you did. Ask about a big one.
3. Run `macos/install.sh`; it builds the engine itself (`macos/engine.sh --release`). It's
   done when it prints "Installed", not just when it exits 0.
4. Tell each terminal its change is installed, and tell the owner in one line: what's in, and
   to Restart to Update when they want it. Never restart or quit their Wex.

Don't ask the owner whether to install.

## Merge into main, only when the owner says

1. Run `wex +peers`, and settle every `ask` or `conflict` peer first.
2. Run `macos/check.sh` and fix what it finds, or report it to the owner.
3. Have a helper audit what goes public, following `public-audit.md` beside this file. On
   STOP, don't push: fix it, or ask the owner, then audit the new commit. Something taken out
   has to leave the history too, not only the last commit. A git hook refuses the push
   without a PASS; never go around it (`--no-verify`).
4. Push the install branch to `origin`.
5. Run `gh pr create --repo getwex/wex --base main --head <branch>`, with a title in the
   commit title format and a body listing each terminal's change and its hand checks.
6. Run `gh pr merge --repo getwex/wex --merge`, then `git push origin --delete <branch>` for
   the remote copy only. Not `--delete-branch`: it would also switch this worktree off its branch.
7. Update `main` by fast-forward, never a reset: `git fetch origin main:main`, then
   `git merge --ff-only main` on the install branch.
8. Tell every terminal in the zone to merge `main`, and tell the owner the PR link.

Always pass `--repo getwex/wex`: this checkout also has Ghostty's repo as `upstream`, and
nothing is ever opened there.

## Keep the owner's rules

Never approve `rm -rf`; queue a deletion in `pending-deletions.md` (see
`.wex/team/rules/deleting-files.md`). Put that rule in every helper's brief.
