---
name: wex-queue
description: Shows the owner, as a card in the terminal, this session's queue of tasks in order (what it's working on now, what's next, what waits on the owner, and what it finished today). Use when the owner asks "what's in your queue", "what are you working on", "how many tasks do you have" or "what's left". Only this terminal's own tasks; for the work it knows overall, use wex-what-i-know.
---

# This terminal's queue

The owner reads the card, not prose: they use it to see what's coming and to reorder it.

## Steps

1. **Gather it from this conversation**, the summary at its top included: the requests you were given, by the owner
   or relayed by other terminals, and your own task list. Each task is one row, in this order:
   - `working`: the one you're on now.
   - `next`: queued, in the order you'll do them. Start each with its number, `1 `, `2 `, so the owner can say
     "do 3 first".
   - `you`: waiting on the owner: a pick, an OK, an answer. Its note is the question, in a few words.
   - `done`: finished today in this terminal. Its note is "installed" or "waiting to install", nothing else.

   Each row's `cells` are the task in a few plain words, then who asked: "you", or "you, via <terminal>" for a
   relayed request. No commit hashes, paths or flags. At most 10 rows. Then `next`: what you'll do next and how
   to change the order, in one sentence.
2. **Print the card** with `wex +card`, the JSON as its input:

       wex +card <<'EOF'
       {"title": "Queue", "where": "<terminal name> · 1 working, 2 next, 1 for you",
        "head": ["TASK", "FROM"],
        "rows": [{"cells": ["Drag zones in the side menu", "you, via rename"], "state": "working", "note": "now"},
                 {"cells": ["1 Page row flash", "you"], "state": "next"},
                 {"cells": ["Now line redesign", "you"], "state": "you", "note": "pick A, B or C?"},
                 {"cells": ["Pan flash fix", "you"], "state": "done", "note": "installed"}],
        "next": "Page row flash, then ages. Say \"skip 1\" or \"do 2 first\" to change the order."}
       EOF

   Give the call the description "Show this terminal's queue, as a card". In Wex, Claude's terminals show the
   card in full, in color, under that line.
3. **Reply in one line**: the `next` sentence, or the owner's waiting question if there is one. In Codex or
   Gemini, whose terminals fold command output, paste the printed card in a code block first.

## For the Queue panel

Wex's bottom bar has a Queue button. Its first tap and its Refresh type `/wex-queue panel`, or "Use the wex-queue
skill, for the Queue panel." Then the card goes to the panel, not the conversation:

- Gather the same rows, and print with `wex +card --panel` (same JSON). Give the call the description "Send the
  queue to the Queue panel".
- Reply with nothing more than "Sent to the Queue panel."

## Don't

- Don't open a page or an artifact for this: the card in the terminal, or in the Queue panel, is the answer.
- Don't list other terminals' tasks as yours. A task you passed to another terminal leaves this queue: that
  terminal owns it now, and it doesn't come back.
