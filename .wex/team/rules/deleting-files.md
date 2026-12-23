# Deleting files

- Never approve an `rm -rf` prompt, and never let a deletion block work. Cancel it, and ask
  whether it's needed at all: write to a new name, use a fresh folder, or leave it.
- If it's needed, queue it in the project's `pending-deletions.md`:
  What | Command (literal paths) | Why | Pros | Cons | Still needed?
  Carry on, and show the owner the table at the end for one OK.
- Only the owner's yes approves a line. A hook on the owner's Mac refuses a recursive `rm`
  without it; never look for a way around it.
- The one exception is Wex's own: after `wex +feature done`, a notice in Wex asks the owner to delete
  the folders of the debug windows that terminal opened, or Wex deletes them if they said to from now
  on. They hold only an app copy and sample data. Don't delete them by hand, or answer for the owner.
- Put this rule in every subagent's or helper's brief.
- Archive, don't delete, anything someone may want later, such as pages an agent made.
