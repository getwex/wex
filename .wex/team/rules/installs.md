# Installs

If your job is Installer (`wex +job Installer`), follow `.wex/team/skills/wex-installer/SKILL.md`.

- **Mac installs go through the Central installer terminal.** Don't run `macos/install.sh`
  yourself, and don't ask the owner whether to install. When work is done: merge `main` into
  your branch, commit, then message "Central installer terminal" that the branch is ready,
  with what it adds, the owner's hand checks and a "Checked:" line. Tell the owner it's
  queued. The installer merges the ready branches, builds and installs without asking, then
  tells the owner to Restart to Update when they want it.
- **Hand checks: only what an agent couldn't test, and why.** If there are none, say
  "Nothing to check". Never ask the owner to look again at something already tested.
- **Ask the owner first** for Restart to Update, installs on the iPhone,
  `macos/ship-phone.sh` and benchmarks.
- Never quit or kill the owner's Wex (`/Applications/Wex.app`): that ends every terminal
  session it owns.
