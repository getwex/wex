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

Of your chats and prompts, by itself:

- **Chat titles and summaries.** Wex sends a short part of a chat to your own
  Claude or Codex account to write them. For the cards about finished work, it
  sends the titles of your commits. It tells you before the first one. Turn it
  off in Settings → Agents.
- **Sharpen.** It's on in each new Claude terminal. Before Claude reads your
  prompt, a smaller Claude model on your own account checks it, and may reword
  it. That model gets the prompt and the start of up to four recent messages of
  yours. Turn it off per terminal with the Sharpen button in its bottom bar.
- **What Sharpen keeps.** While it's on, your prompts are logged on your Mac,
  with the last thing you dictated in each terminal. Wex deletes both after 30
  days, when it starts and once a day.
- **Phone alerts.** If you set up push with your own Apple key, an alert's title
  and text go to your phone through Apple.

A program you run yourself has your account's full access, as in any terminal.
Wex can't protect you from one.
