# Git, commits and pull requests

These win over any playbook (pstack or others) that assumes a GitHub team workflow.

- **One PR per merge into main, and only the installer opens it.** A terminal's work ends at
  small, ordered commits on its branch, handed to the Central installer terminal; skip a
  playbook's PR, babysit, shipping and autopilot steps with a one-line note
  (`Skipped here: <step>. Team rules: the installer opens the PR.`). When the owner says to
  merge, the installer pushes its batch branch, opens one PR with `--repo getwex/wex`
  listing each terminal's change, merges it as a merge commit, and deletes the remote branch.
- **Nothing goes public without an audit.** Before every push to getwex/wex, a helper reads all
  of what goes out, history included, for secrets, personal details, private designs and
  unsafe code (`.wex/team/skills/wex-installer/public-audit.md`). A git hook refuses the push
  until it passes; never use `--no-verify`. The hook also scans every file in the commit.
- **Never force-add an ignored file** (`git add -f`). Plans, specs, brainstorms, mockups,
  work logs, captured screens and anything about the owner stay out of the repo; test data
  uses made-up names and text.
- **Always name the repo.** This checkout has two remotes: `origin` (getwex/wex) and
  `upstream` (ghostty-org/ghostty). Every `gh` call that writes passes `--repo getwex/wex`;
  nothing is ever opened, commented or pushed on Ghostty's repo. AGENTS.md's "Never create a
  PR" lines are Ghostty's own and stay; they mean its repo.
- **No issues.** Never open one.
- **Commit titles:** `wex: <area>: <what is now true>`, such as
  `wex: canvas: the + button opens one tickets panel`. Not Conventional Commits. Commits
  before 2026-12-15 start with `lostty:`, the app's old name.
- **`main` is the base.** Finished work merges into `main` as a merge commit (not a squash)
  only when the owner says, after `wex +peers` and `macos/check.sh`. Then push `main` to `origin`.
  The repo is public: push nothing else unless asked, and never force-push.
- **Your own branch only.** Commit often; `wip:` and repro-first commits are fine. Rebase,
  amend or move only your own branch, before anything has merged it. Never `main`,
  `UI-improvements`, or a branch another worktree has checked out or merged from. Never
  `reset --hard` such a branch, and never reset from `origin`: pass work between subagents
  with local merges.
