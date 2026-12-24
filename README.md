<div align="center">

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/wex/wordmark-dark.svg">
  <img alt="wex" src="images/wex/wordmark-light.svg" width="160">
</picture>

### One canvas for all your coding agents.

Run **Claude Code**, **Codex** and **Gemini** side by side on your Mac.<br>
See which one needs you. Answer it from your desk, or from your iPhone.

[![License: MIT](https://img.shields.io/badge/license-MIT-3FB27F?style=flat-square)](LICENSE)
[![macOS and iOS](https://img.shields.io/badge/platform-macOS%20%7C%20iOS-211E26?style=flat-square)](#get-started)
[![Built on Ghostty](https://img.shields.io/badge/engine-Ghostty-4C8DF6?style=flat-square)](https://ghostty.org)

[Get started](#get-started) · [What it does](#see-every-agent-at-once) · [iPhone](#leave-your-desk-not-your-terminals) · [Get help](SUPPORT.md)

<br>

<img src="images/wex/hero.png" alt="The Wex Mac app: a dotted canvas with terminal cards grouped into colored zones, a side menu counting what waits and what works, and a map of the whole canvas" width="100%">

</div>

## Why Wex

One coding agent fits in a tab. Ten don't.

Once you run agents across projects and worktrees, you lose track: which one is working, which one has sat on a permission prompt for twelve minutes, and what you asked it an hour ago.

Wex puts every terminal on one canvas, tells you in plain words what each agent is doing, and brings the one that needs you to the front. It's a native Mac app on [Ghostty](https://ghostty.org)'s terminal engine, with an iPhone app for when you walk away.

## See every agent at once

Every terminal is a card on the canvas. Group cards into colored **zones**, one per project or feature. Zoom out to see everything, or click the map in the side menu to jump across.

- **The side menu counts for you.** Each zone shows how many terminals wait, how many work and how many are open.
- **<kbd>⌃</kbd><kbd>⌘</kbd><kbd>J</kbd> jumps to whoever needs you.** Permission requests first, then failures, then the longest wait.
- **A new card in one popup.** <kbd>⌘</kbd><kbd>T</kbd>, pick a folder, an agent (Claude, Codex, Gemini or a shell), and press Return.
- **Tidy in one click.** Arrange a zone, or all of them, into rows, columns or a grid. <kbd>⌘</kbd><kbd>Z</kbd> puts it back.

## Every card tells you where it stands

<img src="images/wex/feature-card.png" alt="One Wex terminal card with its parts labeled: smoke in the header while the agent works, helper rows, the pinned task, a plain-words status line, background tasks and the bottom bar" width="100%">

- **It says why it stopped.** "Needs your OK", "Has a question", "Failed" or "Ready for response". Never just a blinking cursor.
- **Your request stays pinned.** The card keeps what you asked, in a few words, across restarts.
- **A quiet light dims.** No news for 30 minutes and the card says so, instead of pretending it's done.
- **Helpers share the card.** When an agent opens a helper in the same worktree, it joins the card as a row. Click a row to see its terminal.

## Race agents on one prompt

<img src="images/wex/feature-race.png" alt="Three agents racing the same prompt side by side in one zone, each card showing lines added and removed, with a Keep This One menu on the winner" width="100%">

**+ → Race…** sends one prompt to 2 to 5 agents. Each works in its own Git worktree, side by side in a new zone, and each card shows the lines it added and removed. Right-click the best one and choose **Keep This One**. Wex asks before it throws the others away.

## Talk to any agent. Ask across all of them.

<img src="images/wex/feature-voice-ask.png" alt="Left: dictating a prompt into a terminal with the backtick key. Right: asking what's waiting across every terminal and ticket" width="100%">

- **Press <kbd>`</kbd> and talk.** Your words show in the terminal and send when you pause. <kbd>Esc</kbd> throws them away. It all runs on your Mac.
- **Search or ask.** Find a terminal by name, or ask a question across your open terminals and tickets. The answer links to each card it mentions.

## Tickets, crews and review

<img src="images/wex/feature-tickets.png" alt="A ticket board with Queued, Working, Review and Blocked columns beside a diff with a note on one line" width="100%">

- **A ticket board per feature.** A manager agent hands tickets to other agents and hears back when one is ready for review or blocked.
- **Order and repeats.** A ticket can wait for another (`--after TB-6`), or repeat hourly, daily, on weekdays or weekly.
- **Honest handoffs.** An agent that stops without reporting gets a "Stopped" chip. Wex never types into an agent for you.
- **Review on the canvas.** Open a card's diff beside it, leave notes on lines, and drag the notes onto any agent's card to send them.

## Leave your desk, not your terminals

<img src="images/wex/feature-phone.png" alt="The Wex iPhone app: a list of terminals with the ones that need you first, Yes and No buttons on a permission request, and a live terminal" width="100%">

Every terminal keeps running on your Mac. The iPhone app opens the same session: same output, same prompt, same half-typed command.

- **The one that needs you is first.** Waiting terminals sort to the top, with the reason.
- **Yes, No or a quick reply.** Answer a permission request without opening the terminal.
- **Start something new.** Tap **+**, pick a folder on your Mac, choose Claude, Codex or a shell.
- **Stay Awake.** Your Mac stays reachable with the lid closed, and turns that off itself at a battery floor.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/wex/diagram-phone-dark.svg">
  <img alt="How the phone reaches the Mac: SSH, with a key that never leaves the phone, through your own Tailscale network, straight to the Mac. No Wex server." src="images/wex/diagram-phone-light.svg" width="100%">
</picture>

Your phone talks to your Mac directly, over SSH, inside your own [Tailscale](https://tailscale.com) network. **There is no Wex server.** The phone's SSH key never leaves the phone.

<sub>The pictures above are illustrations drawn from Wex's real layout and colors, with example projects.</sub>

## Get started

**[Download Wex for Mac](https://github.com/getwex/wex/releases/download/beta/Wex-Beta.dmg)** (macOS 14 or later), open it, and drag Wex to Applications. Then run `brew install tmux`, which keeps your terminals running when Wex restarts and lets the iPhone app reach them. Wex is in beta, and tells you when there's an update.

Or build it yourself. **You'll need** a Mac on macOS 15 or later, [Xcode 26](https://apps.apple.com/app/xcode/id497799835) (open it once) and [Homebrew](https://brew.sh).

### 1. Build Wex on your Mac

```sh
git clone https://github.com/getwex/wex.git
cd wex
macos/setup.sh --tools-only
macos/install.sh
open /Applications/Wex.app
```

`setup.sh --tools-only` installs what the build needs (Zig, tmux, the Metal toolchain) and may ask for your password. `install.sh` builds Wex Beta, the build this page shows, into Applications.

Press <kbd>⌘</kbd><kbd>T</kbd>, pick a folder and an agent you've already installed and signed in to, and follow the prompt to connect its hooks.

To update: `git pull`, run `macos/install.sh` again, then choose **Restart to Update** in Wex's menu bar. Your terminals stay open.

<details>
<summary><strong>2. Put Wex on your iPhone</strong> (optional)</summary>

<br>

You'll need an iPhone on iOS 17 or later, its cable, and a free [Apple Account](https://account.apple.com).

1. In **Xcode → Settings → Accounts**, click **+** and sign in with your Apple Account.
2. Plug in the iPhone, unlock it, tap **Trust**, then run:

   ```sh
   macos/install-phone.sh
   ```

3. The first time, the phone may ask you to turn on **Settings → Privacy & Security → Developer Mode** (it restarts), and to trust your account in **Settings → General → VPN & Device Management**. Then run the script again.

With a free Apple Account the app stops opening after 7 days; run the script again to renew it. A paid developer account makes it last a year.

</details>

<details>
<summary><strong>3. Pair them</strong> (optional)</summary>

<br>

1. Install [Tailscale](https://tailscale.com/download) on the Mac and the iPhone, and sign in to both with the same account.
2. On the Mac, open **Wex → Phone Access…** and fix any row without a ✓. Each row says what to click.
3. Click **Pair a Phone…**. On the iPhone, open Wex, tap **Pair with Mac** and scan the code. Click **Allow** on the Mac.

More in [Wex on your iPhone](docs/phone-access.md), or set the Mac up [by hand](docs/phone-host-setup.md).

</details>

## Security

- Text a terminal shows (a log, a web page, a file) can't control Wex. The app acts only on commands signed by its own `wex` command.
- A project's `.wex/setup` script runs only after you've seen and approved it, and asks again when it changes.
- Found a problem? [Report it privately](SECURITY.md).

## Built on Ghostty

Wex is built on [Ghostty](https://ghostty.org), the fast, native terminal by Mitchell Hashimoto and the Ghostty contributors. Every character you see is drawn by Ghostty's engine. Wex adds the canvas, the agents and the iPhone on top.

If you love how fast Wex feels, that's Ghostty. [Go give it a star](https://github.com/ghostty-org/ghostty).

## More

- **[Skills](skills/README.md)**: what Wex teaches Claude Code and Codex, such as opening a helper terminal.
- **[Contributing](CONTRIBUTING.md)**: build, test and debug Wex, report a bug, send a change.
- **[Support](SUPPORT.md)**: when a build fails or the phone can't connect.
- **[Upgrading](UPGRADING.md)**: merging a new Ghostty release into Wex.

## License

MIT, like Ghostty before it. See [LICENSE](LICENSE). Wex was called Lostty until December 2026. The Claude, OpenAI and Gemini names and marks belong to their owners; Wex isn't affiliated with them.
