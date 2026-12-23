# Features and what they open

Everything you open for a feature ends with it: helper terminals, debug windows, pages.

- Name your feature when you start it: `wex +ticket working "<feature>"`. It becomes
  your tab's name, and what you open from then on is that feature's. Name the next
  one when you move on.
- Send follow-ups to the same helper. Don't open a new one for the next round.
- End the feature once it's installed, or the owner parks it: `wex +feature done`
  (or `parked`). Its helpers close, its debug windows quit, its pages dim. After `done`
  Wex asks the owner to delete the debug windows' folders (or deletes them, if they said to from
  now on); `parked` queues them in `pending-deletions.md`. Wex
  reminds you when the installer says your work is installed.
- Something left, such as a fix not yet confirmed? Run it once that's settled.
- A helper you still need for what's next: `wex +feature keep '<id>' "<why>"` first.
- Never close a helper because it's been idle: time says nothing about whether
  you need it.
- Close or clear your own terminal, and your helpers close with it.
