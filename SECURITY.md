# Security

## Report a problem

Please report it privately: open the repository's **Security** tab and choose
**Report a vulnerability**. Don't put it in a public issue, pull request or
discussion.

Say what someone could do with it, and the steps to see it happen. Wex has one
maintainer, so a reply can take a few days.

## What gets fixed

Only the latest version of Wex.

Wex is built on [Ghostty](https://github.com/ghostty-org/ghostty). If the
problem is in Ghostty too, please report it to them as well.

## What Wex protects against

- Text a terminal shows (a log, a web page, a file) can't control Wex: the app
  acts only on commands signed by its own `wex` command.
- A project's `.wex/setup` script runs only after you've seen and approved it,
  and needs approval again when it changes.
- A link or dropped text from a terminal is checked before it opens or runs.

## What Wex sends, and keeps

- **Chat titles and summaries.** Wex sends a short part of a chat to your own
  Claude or Codex account to write them. It tells you before the first one.
  Turn it off in Settings → Agents.
- **Sharpen.** While it's on, your prompts are kept in a log on your Mac, for
  30 days.

A program you run yourself has your account's full access, as in any terminal.
Wex can't protect you from one.
