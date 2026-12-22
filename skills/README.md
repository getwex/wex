# Wex skills

Skills that let Claude Code and Codex work with Wex. Wex installs them with its agent hooks
(Claude Integration…) into `~/.claude/skills/` and `~/.codex/skills/`, and updates or removes them with the hooks.
It only touches folders named `wex-*`, and retires the `lostty-*` ones it installed before the rename.

| Skill | What it does |
| --- | --- |
| [wex-close-check](wex-close-check/SKILL.md) | Wex asks it when you close terminals from the canvas, or you ask a terminal whether its work is done: the agent checks for unfinished work and answers `wex +close-check done`, so Wex closes the terminal, or replies with what's left. |
| [wex-open-terminal](wex-open-terminal/SKILL.md) | Opens a visible Wex terminal in a folder (`wex +open-terminal`) and starts Claude or Codex there with a directive, instead of a hidden subagent. |
| [wex-what-i-know](wex-what-i-know/SKILL.md) | You ask a terminal what it's loaded with: it prints a card of the work it knows (each area, what's done, its state), what it fits and its next step. `wex +card` draws it; in Wex, Claude's terminals show it in color. |
| [wex-queue](wex-queue/SKILL.md) | You ask a terminal what's in its queue: it prints a card of its tasks in order (working, next, waiting on you, done today) and who asked for each. `wex +card` draws it; in Wex, Claude's terminals show it in color. |
| [wex-canvas-map](wex-canvas-map/SKILL.md) | You point at terminals by where they sit on the canvas ("the one to my left", "the top row"): it prints this terminal's neighbours by side and distance, so the agent knows which ones you mean. |
| [wex-captain](wex-captain/SKILL.md) | The Captain terminal's routine (`wex +job Captain`): one friendly partner per zone who catches you up, carries instructions to the other terminals, and proposes approvals and closes for you to tap. |

Each skill is a folder named `wex-<name>` with a `SKILL.md` and any scripts it runs.
