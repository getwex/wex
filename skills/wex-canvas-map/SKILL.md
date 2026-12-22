---
name: wex-canvas-map
description: Finds which terminals the owner means when they point at them by place on the Wex canvas, such as "the three terminals above this one", "the one to my left", "the card below" or "the top row". Prints this terminal's neighbours by side and distance, with each one's session name and tmux name. Use when the owner names terminals by where they sit, before acting on, messaging or answering about them. To start a new terminal beside this one, use wex-open-terminal.
allowed-tools: Bash(python3 -I ~/.claude/skills/wex-canvas-map/canvas-map.py), Bash(python3 -I ~/.codex/skills/wex-canvas-map/canvas-map.py)
---

# Which terminals does the owner mean?

The owner names terminals by where their cards sit on the canvas. Don't guess from names or from what this
session is working on: read the map.

## Steps

1. Run the map from this skill's folder:
   `python3 -I ~/.claude/skills/wex-canvas-map/canvas-map.py` (Codex: `~/.codex/skills/...`).
2. Match the owner's words to its rows:
   - "above", "below", "left", "right": the rows on that side. Nearest first, then left to right.
   - A count ("the three above"): the first that many rows on that side.
   - One card can hold several terminals, joined by `+`. "Terminal" usually means a card; if the count only
     fits when panes are counted, or doesn't fit at all, ask the owner and name each candidate.
   - "(offset, not straight above)" means the card is past that side but not in line with this one. Count it
     only when the owner's count needs it.
3. Use the tmux name in brackets to find the session: it's the `terminal:` line in `wex +peers` and the
   location in ListAgents. A row named "shell" may still run Claude; ListAgents shows it.
4. Say which terminals you took them to mean, by session name, before you act on them.

The map is Wex's saved layout, written every few seconds. If it says this card isn't there yet, wait a few
seconds and run it again. It only lists cards in this terminal's zone.
