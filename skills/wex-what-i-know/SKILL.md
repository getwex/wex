---
name: wex-what-i-know
description: Shows the owner, as a card in the terminal, the work this session knows well, so they can pick what to assign it. Lists each area worked on, what was done and its state (done, waiting, an open idea), then the kinds of work it fits and the next step. Use when the owner asks "what are you loaded with", "what do you know", "summarize your context" or "what work can I assign you". Not for handing work on to another session, which is wex-open-terminal.
---

# What this terminal knows

The owner reads the card, not prose: they use it to pick this session's next job.

## Steps

1. **Gather it from this conversation**, the summary at its top included. Each area you worked on is one row:
   - `area`: two or three words the owner would use ("Wex rename", "Sleeping terminals").
   - `did`: what is now true, in a few plain words. No commit hashes, paths or flags.
   - `state`: `done` (merged, installed, answered), `waiting` (on an install, a review, another terminal) or
     `idea` (found or proposed, not built: the owner's call).
   - `note`: the state in one or two words, such as "installed", "in main", "next install", "your call".

   At most 8 rows, most recent first. Then `fits`: the kinds of work you could pick up fast, as a short list. And
   `next`: the one step you'd suggest, as a question.
2. **Print the card** with `wex +card`, the JSON as its input:

       wex +card <<'EOF'
       {"title": "What this terminal knows", "where": "<worktree> · <branch>",
        "rows": [{"area": "...", "did": "...", "state": "done", "note": "installed"}],
        "fits": "...", "next": "..."}
       EOF

   Give the call the description "Show what this terminal knows, as a card". In Wex, Claude's terminals show the
   card in full, in color, under that line.
3. **Reply in one line**: the `next` question. The card already says the rest. In Codex or Gemini, whose
   terminals fold command output, paste the printed card in a code block first.

## Don't

- Don't open a page or an artifact for this: the card in the terminal is the answer.
- Don't list work from other terminals as yours. Name a peer's work only to say it's theirs.
