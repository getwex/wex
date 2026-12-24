# Wex Beta · Orca

This edition is Core Wex plus ideas from [Orca](https://github.com/stablyai/orca),
an open-source app that runs coding agents side by side, adapted to Wex's canvas.

Go back to Core any time: menu bar → Edition → Core. Your terminals keep
running, and Core's canvas, zones and tickets are untouched; this edition
keeps its own data in `~/Library/Application Support/Wex/editions/orca/`.

## What it adds

### Seeing what needs you

- **Zone counts.** The side menu's zone pills count waiting, working and
  all terminals. Zone labels on the canvas show only the color square and
  the name, as in wex.
- **It says why it waits.** When a terminal stops for you, it says "Needs
  your OK" (Claude asks to run something), "Has a question", "Failed" (an
  error ended its turn) or "Ready for response".
- **Jump in order.** ⌃⌘J goes to permission requests first, then failures,
  then the longest wait. There is no Jump button in the title bar; the
  side menu's amber pills show what waits. The command palette
  shows each card's state and zone.
- **A quiet light dims.** If a terminal's light keeps running with no news
  for 30 minutes, it dims and says "no update in 34m". It is never shown as
  done just because it went quiet.
- **Fewer, clearer pings.** Notices say "needs permission", "finished" or
  "failed". You get none for a stop you caused, and ticket agents ping only
  for review or blocked.
- **Banners when you're away.** When Wex isn't the front app, a macOS
  banner tells you, and clicking it opens the card. Choose Off, Needs You
  Only (the default) or All in the menu bar menu.
- **Nothing is lost while Wex is closed.** What Claude does while Wex
  is quit or restarting is kept with the terminal, and Wex picks it up
  when it opens again.
- **Only real Claude sessions light a terminal.** Claude background jobs, and
  Cursor, Grok or Devin borrowing Claude's settings, no longer do. Codex
  terminals show what Codex is doing, and stop their light at once when you
  press Esc.

### Captain

- Choose Captain on a Claude card or run `wex +job Captain`. One Captain
  coordinates a zone. Its pinned compass opens the same Wex View conversation.
  A dot means a decision is waiting. Show terminal reveals the shell.
- The Captain reads a local zone summary with `wex +captain zone`, adds
  sources, decisions, rules or promises to a reply with `wex +captain show`,
  and queues a message for a Claude lead with `wex +captain tell "Name"`.
  Typing waits for a free input. A started turn still needs a real answer.
- You choose which actions to approve and which finished terminals to close.
  Wex rechecks each terminal and keeps its folder. Installer still handles
  installs and merges. Saved rules and attachments live under
  `editions/orca/captain/`. Chat stays in Claude’s conversation.
  Promises update when the Captain reports again, without background model calls.
- The Captain's card matches the approved mockup: one header (compass, Captain, zone name, Show terminal) drawn over the card's own, whose clicks still move and select the card; replies with terminal names as tappable chips and the steps folded into "Show sources"; three suggestion pills with "More…"; a promise pinned on the right under your message, with Cancel; close and approval cards that stay under the reply that offered them.
- The zone summary ends each lead's row with its last answer, so the Captain can report what a lead said. A message he sends keeps one receipt row, which updates in place (queued, delivered, started). Wex then follows the lead's turn by itself: "needs you" while it asks, "replied", "failed" or "stopped" at its end. Only the Captain marks it done.
- His routine ships in the app as the `wex-captain` skill (`skills/wex-captain/`); `wex +job Captain` tells the agent to print it with `wex +captain skill`. A Claude started as Captain from the new-terminal picker gets the same line from Wex's existing start hook, as it does after a clear or compact. It adds no hook of its own.
- Before its first message, the card says how many terminals need your answer, "All quiet" when none do, or that Claude isn't running. When Claude hasn't reached its input box, such as at its trust question, the card says so and "Answer in the terminal" shows the shell.
- "Start Claude" on the card starts it when it isn't running. If the shell is busy with something else, the button shows the terminal instead.
- Only Claude can be Captain: the job is dimmed in the new-terminal picker while another agent or Shell is chosen.
- A Captain also covers the zones inside his, except one with a Captain of its own.
- After you approve, he can close a finished terminal that has fallen asleep.
- A message to a sleeping terminal, or to a sleeping Captain, wakes it first.
- A message to a slow Claude waits up to 15 seconds for it to show in the box before Wex gives up on sending it.
- A swipe over the Captain you are using stays in his card: the canvas does not slide under his header, chips or message box. The Wex view does the same below its header.
- Cards and receipts follow the terminal they were made for, even after it renames itself. An approval or close that didn't go through shows its reason without a green tick.
- A click in the chat goes to what's under the pointer (a button, text), not to the terminal hidden behind it. "Save rule" never adds a rule twice, and a button that can't act says why on its card.
- Picking Captain for a card outside a zone, or in a zone that has one, shows a toast saying why it didn't take.

### Zone settings

- **The gear.** Each zone's label has a gear; it opens that zone's page over the canvas. Esc, the red dot or a click outside closes it (not while a rule is half written), and another zone's gear switches to that zone. For a zone inside another, the path at the top ("Wex › App") goes to the outer one.
- **Copy and paste.** ⌘C, ⌘V and ⌘X work in the page's boxes, and in any other text box in the main window. A rule's words can be selected and copied without editing it; the pencil, or the row beside the words, edits it.
- **Zone Settings** has all the old pop-up had: name, color, folder, ticket prefix, brief, boundary, Zoom to Zone and Remove Zone, now with Undo for a few seconds.
- **Preferences.** The agent and job lit first when you open a terminal in the zone, when its idle Claudes go to sleep, and mute, which still lets approval prompts through. A zone inside another follows the outer one until you choose. Start tickets automatically and Manager are here too.
- **Rules** has a tab each for Captain, Installer, Monitor and Feature; any other job counts as Feature. Give a rule to one of them or to Everyone; a zone inside another also gets the outer zone's rules. The Captain's "Save rule" adds to the same list.
- **Who reads them.** An agent (Claude, Codex or Gemini) is told its job's rules when it starts and after a clear or compact, when it takes a job with `wex +job`, and when its card moves into the zone. An agent already running hears about an edit at its next clear or compact.
- Rules are plain text files, one per profile, in `editions/orca/captain/<zone id>/`; the Captain's stay in `memory.md`. The hook is Wex's own start hook; nothing new is installed.

### Tickets and managers

- **Agents hear what happened.** When a ticket goes to review or gets
  blocked, Wex types a one-line note into the manager's terminal once
  it's free, and the manager reads the details with `wex +ticket show`.
  If an agent reports a ticket wrong, Wex tells it why.
- **Tickets go in carefully.** Wex checks the text before pressing
  Return, makes sure the agent started, and puts the ticket back in line if
  not. Every ticket reminds agents to report honestly, not start other work,
  and ask you in the terminal.
- **Stopped without a word.** If a ticket's agent finishes without saying
  the ticket is ready or blocked, the ticket gets an orange "Stopped" chip
  and the card counts as needing you. Its manager is told and you get a
  notice. Wex never types into the agent for you.
- **One ticket after another.** A manager can add a ticket that waits for
  another one: `wex +ticket add Login "Logout button" --after TB-6`. The
  ticket shows "after TB-6" and starts only once TB-6 is done.
- **Repeating tickets.** Give a ticket a Repeat (hourly, daily, weekdays or
  weekly) in its inspector and a fresh copy joins its feature's board on
  schedule. An optional check command can skip a run. If your Mac was
  asleep, only the latest missed run happens, and only within 12 hours.
  Turn this off in the board's settings.
- **See the crew.** Point at a manager's card, or a card working one of its
  tickets, and thin lines link them, colored by the ticket's state.

### Starting and racing agents

- **Installer terminals show the install queue.** A terminal whose job is
  Installer (`wex +job Installer`, or Installer in the new-card popup)
  shows the queue over its shell, as the Monitor does: drag the bar under
  it to share the card, or fold it to one line. It has three columns, read
  from git in the terminal's folder every 5 seconds: Next (what its branch
  has past the installed app's build), Installing (what's in the install
  running now, and when it started) and Installed (what's in the app but
  not in main yet; a change leaves once main has it). Each column groups
  changes from one branch into a single card. Direct changes stand alone.
  The bold line names what changes in the app. One short line can explain
  what you’ll notice. GPT-6 Luna writes each new card through
  Codex. If it can’t, Claude Haiku tries next. A plain label stands in
  while you wait or if neither answers. In Usage, the Codex weekly split
  estimates “Wex: install cards” from tokens. Haiku calls appear under
  “Install cards” in Claude’s split. Cached cards cost no new calls.
  The counts are cards. The top row links to
  the last pull request merged into main.
  `wex +job Installer` also tells the agent to follow the
  installer skill, `.wex/team/skills/wex-installer/SKILL.md`.
  An Installer started from the new-terminal picker is told the same.
  Nobody has to name the job: a terminal that finishes `macos/install.sh`
  becomes the Installer by itself. `wex +job Feature` undoes it.

- **Race agents.** + → Race… sends one prompt to 2 to 5 agents. Each works
  on its own copy of the latest code, side by side in a new zone. Each card
  shows how many lines it added and removed. Right-click the best one and
  choose Keep This One; Wex asks before throwing the others away.
- **New worktrees are ready at once.** A new worktree gets the build files
  it needs right away and starts from the latest main. A repo can add a
  `.wex/setup` script (`.lostty/setup` still works); each new card runs
  it before the agent starts, where you can see it.
- **Pick the folder, agent and job in one popup.** A new card (⌘T, ⌘N, +
  New Terminal) shows a search field over three columns, read left to
  right: Recent folders (Search results while you type, Browse… and New +
  at the top), Agent (Claude, Codex, Gemini, Shell) and Job (Feature, Monitor, Installer or Captain).
  The most recent folder, Claude and Feature are lit, so Return starts at
  once. Type "co ce /fea" for Codex in cedar on a feature (the
  agent's name counts once a space follows it). Clicks, ↑↓, 1–4 and Tab
  light a choice; Return, Start or a double-click on a folder starts it.
  Esc clears what's typed, then cancels the new card. Typing widens the
  folders. Until a folder is picked, the popup sits in the middle of the
  terminal, which is blank and takes no keys or clicks (what you type goes
  to the search); the bottom bar is empty and the header's icon is the wex
  logo's tile.
  A card in a repo asks first what it's for (this branch, a new
  worktree, another project).
- **Agents start fast, behind a splash.** The agent you pick starts before
  your shell's startup files (`.zprofile`, `.zshrc`), which often take over
  a second, using the PATH your last terminal had. Until it's ready, the
  terminal shows the Wex wordmark with a band of light running through
  it. The splash lifts when the agent says it started, when you press a
  key, or after 5 seconds. Your shell starts as usual once the agent quits.
  Agents that open agents (`wex +open-terminal`) start the same way.
  The first terminal after an install starts the agent at the prompt, as
  before, while Wex learns your PATH.
- **Talk to any agent.** In a Claude, Codex or Gemini terminal, press the
  backtick key (no Shift) and talk. Your words show across the bottom of the
  terminal, in its zone's colour: faint while Wex is still guessing, solid
  once it's sure. When you pause, a bar fills, and when it's full they're sent.
  Backtick again sends at once, Esc throws it away. It all runs on this Mac.
  After an update, voice takes about a minute to get ready; it starts when
  Wex does, and says so if you talk before then.
- **Wex View (trial).** Right-click a card’s header and choose Wex View
  (Trial) to see its Claude conversation. Choose it again to return to
  the terminal. The card keeps its header and bottom bar.
  It reads like the terminal: the same text size, a little more space
  between lines, one blank line between sections,
  and a frame around it with room on every side, with
  every reply and request in one text column. Steps sit a level in,
  their icons under the reply's words.
  Times, hints and labels are one size smaller and quieter.
  Panels are filled tones with no outlines: code, changes and output
  share one look. Three text levels set the order: your words, Claude's
  reply, then the steps. Only a question has a warm edge.
  Your request starts with ❯ in a raised band.
  An orange dot pulses beside the elapsed time while Claude works.
  The clock says “waiting on you” in amber when Claude asks a question
  or needs permission. When the turn ends, the time runs from your
  request to the last entry in Claude’s file. Replies start with a small dot.
  Code has a Copy button.
  Steps appear as they start, from the first task on. A thin line joins
  their tool icons. Each step has a short description and the time
  from the call to its result. The running step's icon becomes turning
  dots, and its words turn white. More than two finished steps fold into a row with
  the count and last step. Click to unfold them. An edit’s “+3 −2”
  opens the changed lines, even from the folded row; it and a failed
  step's “Output” show a tile only under the pointer or while open.
  Picking an answer in a permission menu reads the terminal's plain
  text, so the menu's colors don't hide it.
  The rounded message box sits directly below the conversation. It
  lights up on hover and has an orange edge when focused. The arrow
  turns white once there's something to send. Return or the arrow sends through the real terminal. While Claude works, a
  message waits its turn and you can edit or cancel it. A command or
  helper left running in the background doesn't hold it. With the box
  empty, the button becomes Stop. Click it or press Esc to interrupt.
  Shift-Tab in the box changes Claude’s mode. The card’s bottom bar
  shows the model and usage.
  Questions and permissions use the numbered choices on Claude’s
  screen. To give your own answer, just type: in the question card, or
  in the message box, where Return sends it as your answer. Check the command and choose Yes for once, “Yes, and…” for
  the scope shown, or No to send Esc. A failed turn offers Show output.
  A plan shows in full: scroll the conversation to read a long one. The
  last line stays above the box as your message grows.
  A new card suggests first asks. If Claude quits, open the terminal
  to start it again. Zoomed out, click once to focus the box. Scroll
  over the active card to read the conversation at any zoom. Over
  another card the same gesture pans the canvas.
- **Agents can open agents.** An agent can open another agent's card beside
  its own (Claude, Codex or Gemini), with a first message and a title
  (`--title`). The new card shows its branch from the start. A new card is royal, as
  one you open is, and can open agents of its own. A helper opened as a tab
  in the asker's card is its peasant and can't open more, so helpers
  never snowball.
- **Helpers stay open until their feature is done.** An agent is told which
  helpers it opened are idle (a minute or more) at three points:
  when it opens another helper, with your next message, and in
  `wex +peers` before an install or merge. It sends follow-ups to the same
  helper, and closes it only when the feature is done, with
  `wex +close-terminal '<id>'`; the tab goes with it. The command only closes the caller's own helpers, and not while one
  is still working.
- **Test copies go when their feature is done.** An agent checks its work in a
  hidden test copy of Wex. `wex +feature done` closes the copies that terminal
  opened, then a notice asks you to delete their folders: Delete or Keep. Tick
  "Do this automatically from now on" and press Delete, and later features' copies
  go without asking (Settings → Agents turns that off again). Until you answer,
  and after Keep, they stay on the list in `pending-deletions.md`. So does one that
  won't close, and all of them when a feature is parked or an earlier feature is
  ended by name.
- **Only royals get edge pills.** A helper that finishes and waits on you
  gets no pill at the window's edge of its own: its royal's pill shows
  instead, with "+2" for two waiting helpers, whether the royal itself
  waits or not. Click it to go to the royal.
- **Helpers share their royal's card.** When an agent opens a helper for
  its own work, the helper doesn't get a card of its own: it joins the
  royal's card. That's when the helper's folder is in the same worktree as
  the folder the agent works in, its terminal's folder, or another tab's.
  The command says whether it made a tab or a card. The card keeps the
  royal's header, and under it a row per helper, in the order they
  opened: the agent's logo, its job over its title. Every job reads
  "Feature", whatever word the agent named, except Monitor, Installer and Captain. An agent names its job with `wex +job "Feature"`: the
  royal when it starts, each helper as its first step, as the
  open-terminal skill tells it. The job changes nothing the agent may do. Click a helper to show its terminal in the
  card (it lights up); click it again to go back to the royal. The round
  button at the header's right folds the rows into one row of helpers
  side by side, each on one line (logo, job, title), which scrolls
  sideways when they don't fit; its arrow points up while they're
  stacked and down once folded, and it unfolds them again. Right-click the header for Show Helpers as Tabs: one row of
  tabs (Tab Mode), with a chevron back to the rows; the card remembers
  its mode across restarts. A card too short for its rows shows tabs.
  Tabs that don't fit scroll sideways.
  Whichever terminal gets the keyboard (a closed helper's neighbour, a
  split key) is the one shown, and when a card stops being a stack every
  terminal shows again. A helper opened with `--branch` gets its
  own card; the skill has agents ask you before opening one.
- **Smoke on a working tab.** While a terminal's Claude works, wisps of
  ASCII smoke drift across its row or title bar. Under the words they stay
  in a low band, so the words stay readable; past the words they rise to
  full height, then fade out a little further on. A thin line along the
  bottom glows with them. The smoke takes the color of the card's zone.
  On a card's header it keeps its screen size at any zoom, as wex draws
  it, and keeps moving while you pan or zoom. With Reduce Motion on there is no smoke.
  Only smoke on screen draws. Smoke within one screen of it (the canvas's
  view, or the side menu's height) keeps moving unseen, so it's ready when
  scrolled to; anything further, covered or hidden pauses and drops its
  bitmap, and is looked at again twice a second.
  An idle tab carries no smoke at all, and smoke far off fills in only
  when it nears the screen, so hundreds of terminals opening cost nothing.
  Settings → Terminal look → Working animation picks the look, and the
  side menu's rows follow it. Smoke is the default. Whatever the choice,
  a working tab shows turning dots right after its title, so it always
  reads as working. The other choices (hairline sweep, edge orbit,
  breathe, scan, off) draw on
  the card instead of smoke: on its edge when it holds one terminal, and on
  the working tab, row or folded chip when it holds several, so you see
  which one works; in the side menu, on the working row. The outline and
  these animations take the colour chosen beside them (coral by default,
  or the zone's); smoke keeps the zone's colour.
  When the work ends, no new wisps start and the last ones drift out. It
  replaces the light that traced the card's edge, which is switched off
  in code (`TraceStyle.deprecated`).
- **Your request stays up.** Once you ask an agent something, its card has a
  pin at the top of the terminal: "Task:" and what you asked in a few
  words, with a rule of `─` under it. Hover it for your request as you sent
  it. A prompt the sharpener rewrote shows as the agent got it, the words
  its terminal shows, so it never doubles that row. Haiku (or Codex) writes the few words, once per request, kept across
  restarts (`task-summaries.json`, by a hash of the request); until it
  answers, the request's first line stands in, and a short one-line request
  is its own summary with no call. Settings → Agents has a switch for
  this and for the chat titles Wex writes, and a notice says so before the
  first one is sent. At the bottom of the terminal, above any
  background task rows, a rule and the now line: a status mark (green
  working, amber waiting, red failed, grey done), what the agent does right
  now with the step's time (in the step lines' own words: "Edit
  index.html"), or "Asks you: …", "Replied: …", "Turn ended". The card
  keeps its size: the pin, the now line and the task rows take their room
  from the terminal, so a card never grows over the one below it.
  The terminal's top row fades in under the pin. In Claude's terminals the
  steps between your request and the answer read as one plain line each;
  ctrl+o still shows every command.
- **Background tasks above the bar.** While an agent has shells,
  subagents, watchers, timers or teams going, each has a 26-point row above
  the bottom bar: how it's doing, its kind, its name, its latest line and
  its time ("quiet 6m · 12:41" when it may be stuck). Failed ones come
  first, then maybe-stuck ones, then the newest; a failed one has × to
  dismiss it, and stays until you do. Click a row for its full output in
  the terminal's place; click it again, "‹ Terminal" or Esc to go back.
- **A bottom bar you arrange.** A card's bottom bar is as tall as a tab
  and holds modules in two lanes, one from each edge. Its buttons work
  at any canvas zoom without changing it. It starts with the
  usage ring (upper arc: what's left of the 5-hour limit; lower arc: the
  week; hover either half to read it; each tab shows the plan of the
  agent running in it: Claude's from its status line, Codex's sent by its
  hook at each turn's end, Gemini's asked of `agy usage` every two minutes
  while a Gemini tab shows), the model (click to switch) and
  Sharpen. Click Sharpen for its switch in this terminal and your latest
  messages; it says "Reading…" while it reads one and "Sent as is" when
  it was fine. A message it rewrote gets a line above the bar, "Sharpened
  your message", with what it added; click the line to see what you typed
  beside what Claude got. The log of your prompts keeps 30 days. In the wex window style that line is
  hidden for now, as in the wex artifact, until its look is redone; its
  code and data stay. Click the empty middle of
  the bar to edit it: every module shows a red X to remove it, and the
  ones the bar lacks (context window, CPU, RAM) drop down as pills under
  the card. Drag a pill into either lane to add it, drag a module to
  reorder it or move it across, or drag it off the card to remove it.
  Escape or a click elsewhere ends the edit. When the lanes meet, each
  scrolls. Your bar is the same on every card, saved in
  `editions/orca/bar.json`.
  The card follows the design too: a 1pt #38333E edge outside the tabs
  and bar, 12pt corners, the terminal at 12.5pt on #121212, inset 12pt
  at the sides and 16pt at the top.
  Each message it reads also gets 1 to 4 tags naming its field ("animation"),
  which Claude reads beside it, and everyday wording becomes the field's own
  term ("standing time" → "hold"); the tags and each swap show with the message.
  The tags pick a short glossary (animation, UI, type, color, performance,
  video) that the rewrite reads, so a term goes in only where its meaning fits.
- **Royal and peasant cards.** A card you opened (⌘T, ⌘N, a new card)
  wears a jewelled gold crown, tipped so it hangs on its top-right corner:
  it's royal. A card another terminal opened (or a race) wears a
  peasant's brown wool cap the same way: it's a peasant, and can't open
  more. Hover the badge to read which.
  In the wex look the corner badge goes: every card has wex's 54pt
  header (Claude's orange spark, Gemini's blue spark or a shell's prompt;
  the job and any ticket; the title under them; "Waiting
  12m" or "Asleep" at the right), so a lone card looks the same as one
  with helpers. A plain shell's header reads "Shell". Headers show no
  crown or cap and no session name. A plain shell (no Claude, Codex or Gemini running) keeps its
  bottom bar too: every card has both bars, always.
- **wex cards.** A card is a terminal (#121015, JetBrains Mono 13 on a
  20pt line, wex's colors) framed by a hairline, with its header and
  bottom bar on wex's surface. The active card's edge turns near-white
  with a faint ring round it, fading in and out as focus moves. The
  bottom bar has Prompt on the left, and the usage ring and model on the
  right. The zone's faint wash over a card is off in this look, so the
  colors stay exact. So are the corner crown or cap and the dark "Ready for response" veil (the
  header's Waiting chip says it). A sleeping terminal fades its text and
  shows wex's pill, "Asleep · click to wake".
- **Only the canvas.** Wex has no terminal windows of their own: New
  Window, the dock, a dropped folder, Services, Shortcuts, AppleScript and
  the first launch all open the canvas. Wex opens on an empty canvas;
  ⌘N, ⌘T and + New Terminal each make a card that asks where, which agent
  (Claude, Codex, Gemini, or Shell for a plain one) and which job. A pane dragged out
  of a card becomes a card, and Move to Window is gone.
- **Change a card's tier.** Right-click a card's title bar. A peasant
  has Make Royal: its line goes and it can open terminals again (handy
  when its royal was closed). A royal has Make Peasant…: the cards it
  opened are let go and become royal, then you click the royal card it
  will serve (Esc cancels).
- **Who works for whom.** A thin line runs from the side of each royal
  card that faces a card it opened, in the colour of the royal card's
  zone, fading toward the helper. It stays faint until you click into
  the royal card or one of its helpers; then it lights up and a short
  pulse runs along it. It follows a card while you drag it.
- **Active card border.** The card you're in has a thin off-white ring
  just outside it. It and the zones' edges stay one fine line wide at
  every zoom, while you pinch too.
- **Continue keeps settings.** Continue brings agents back with the same
  model and permissions they started with. Codex started by Wex doesn't
  stall on update or paste prompts.
- **Quit and Keep Terminals.** Quits Wex but leaves your agents running;
  the next launch puts every card back. A menu setting makes ⌘Q do this too.
- **Discard.** Deletes a worktree you don't want, after asking first.

### Reviewing what agents did

- **Review changes.** Right-click a card's title bar and choose Review
  Changes. A card opens beside it with everything that agent changed. Click
  + on any line to leave a note, then drag the notes chip onto any agent's
  card to send them, or onto empty canvas to start a new Claude with them.
  Notes stay until an agent has them.
- **See what agents make.** An agent can show you a chart or page
  (`wex +visual <file>`). It's listed under that terminal in the side
  menu, with a dot until you open it; the count and arrow at the row's
  right show or hide the terminal's pages. Click a page to open it over
  the window; Esc, × or a click outside closes it. Showing a page again
  marks it new and reloads it if it's open. Right-click a page to remove
  it from the list. The page can't reach the internet.
  Pages can be up to 5 MB, not counting files beside them. An agent that lists
  a bigger one is told to shrink it, and a page that can't open says why.
  A page made from a saved template has its own icon color:
  pink for a UI design, orange for an Explainer, teal for a VFX design.
  A UI design page has three buttons at its bottom right. **Mark**: drag a
  box over a part and note what to keep or change. The box follows
  the design when the page moves or resizes it. **Reshoot**: a
  whole new round with your notes, each one checked.
  **Tweak**: small edits to the current round in place (needs at least
  one note). Both go to the page's own agent, a hidden Claude
  conversation kept beside the page, so the terminal that made the page
  isn't touched. Every draft stays free meanwhile: what you send next waits
  its turn. A spinner left of the buttons shows it's at work; hover it for
  the changes being made and the ones queued.
  **Watch** shows the agent at work in a card; closing the card doesn't
  stop it. The page reloads when it's done, with the new
  changes in the list under the design. If it fails, your notes come
  back.
  The agent is locked into the page's folder, so a page someone sends you
  can't turn it on your files: it can't change anything outside that
  folder, read the rest of your home folder, or go online. It can still
  read the page templates, Playwright's browsers and temporary folders
  (`/private/tmp`), and write in Claude Code's own temporary folder
  (`/private/tmp/claude-<your user id>`), which its shell needs; the
  scratch folders other sessions keep there are closed to it. It's
  refused `rm`, but a script it runs could delete files inside the page's
  own folder. A page keeps at most 200 "looks good" copies, 64 MB in all. It needs Claude Code 2.1.314 or later,
  and the page needs a folder of its own (not loose in Downloads).
  On a Web design page, the circle on a state marks it "looks good to me":
  from then on that state shows a copy of the design as it was (kept in
  `<page>.good/`), whatever a later Reshoot or Tweak changes, until you
  tap the circle again.
  Above them, **Approve** marks the design approved: a profile picture (one
  default picture for now, giving the thumbs up) shows on its left and the
  button turns into **Build**. Click the picture to take the approval back.
  Build needs one approval, and asks the terminal that made the page to
  build the draft on screen. **Cancel build**, beside the "Build sent"
  line, tells that terminal to stop; what it already changed stays, and it
  asks you about it. The approval is kept in `<page>.approvals.json`
  beside the page.
- **Past sessions.** Right-click a zone to see its folder's earlier Claude
  conversations and resume one.
- **Resolve conflicts.** When a merge or rebase stops on conflicts, the
  Branches panel says so, and one button asks that worktree's Claude to
  finish it carefully, never throwing work away.

### Behind the scenes

- **Safer background helpers.** Wex's own little Claude jobs (branch
  summaries, notes, tab titles) ignore every hook, treat what they read as
  data, and a huge file can no longer crowd the rest out of a branch summary.
- **Honest usage split.** The usage line shows what Wex's own share went
  to: notes, tab titles, branch summaries.
- **Skills update themselves, gently.** If you never changed a Wex skill,
  it updates quietly. If you did, Wex leaves it and tells you in Claude
  Integration. Anything it must remove is saved first.
- **Stay awake while agents work.** One menu item keeps the Mac from
  sleeping only while an agent is busy.

### On the phone

- **Needs You or Done.** A terminal waiting on you now says why: "Needs your
  OK", "Has a question", "Failed", or "Done" (it finished and waits for your
  next message). The pills at the top split into Needs You and Done,
  terminals that need you list first, and the 🔔 inbox can show only one
  kind.
- **Quick reply.** Under a waiting terminal there's a reply box. Type and
  send without opening the terminal. Your Mac checks the terminal first, so
  a reply never lands in a permission prompt, a question menu, or a plain
  shell whose Claude has quit. If your Mac can't be reached, the reply isn't
  sent and stays in the box; nothing is sent later behind your back.
- **Yes and No.** When Claude asks permission, the row shows Yes and No once
  the phone has read the prompt on screen. No buttons if it can't find it.
- **Choose how freely a new agent acts.** When you start a terminal from the
  phone, you pick how much the new agent may do on its own, or leave your
  usual settings.
- **Saved prompts.** "continue", "run the tests" and "/compact" to start.
  The speech bubble on the terminal's key row types one (you press Send),
  and the reply box offers them too. Change the list in Settings → Saved
  Prompts.
- **Connection log.** Settings → Connection Log shows the last 50 times the
  phone reached your Mac or couldn't, and why, with a Test Connection
  button.
- **Push (almost).** Your Mac can push a banner to the phone when a terminal
  needs you or finishes, with no server in between. It pushes only when
  you've been away from the Mac for 2 minutes (you can change that), never
  for a terminal you have open on the phone, at most once a minute per
  terminal, and a note you read anywhere takes its banner away. Tapping the
  banner opens that terminal. It needs three things only you can make in
  your Apple developer account: an APNs key, your Team ID, and an App ID for
  the phone app with push turned on. Phone Access → Push to iPhone on the
  Mac lists them, with where to get each.

### The wex look (side menu, canvas and cards)

Ported from the "wex side menu" prototype.

- **A side menu left of the canvas.** It pushes the canvas over rather than
  covering it. Drag its edge to resize it (200–440pt; the width is
  remembered). ⌃⌘S or the button beside the traffic lights hides it, and
  the wex logo then shows in the title bar.
- **Picking terminals.** A click on a terminal in the side menu selects it;
  a double-click moves the canvas to it. ⇧-click selects every terminal
  from the selected one to it. Right-click → Close closes them all, after
  asking once. The Captain is never part of a range.
- **The wex logo.** The word "wex" sits at the top of the menu. Tap it
  to switch to the block WEX; the choice is remembered.
- **The title bar.** The traffic lights sit in the middle of a 40pt row,
  with the side menu button beside them. With the menu hidden, they sit
  on a dark plate with the logo.
- **Search or ask.** Click the box under the logo: it widens into a panel.
  Type to find terminals by name or zone; click one to pan to it. Press
  Return (or pick a suggestion) to ask a question: Claude Haiku reads the
  terminals in the chosen scope (their names, statuses, zones and last
  screen lines) and their tickets, and answers in a few lines, with chips
  for the terminals and tickets it used. The pill in the field ("All
  projects ▾") narrows the scope to one zone; picking that zone again
  goes back to all of them. So does typing "/" and a project's name
  ("/wex", even misspelled): space or Return puts the first match in the
  pill. Backtick in the field dictates, as in a pane: the words fill the
  field, and when you stop talking the send bar fills and asks them
  (backtick sends now, Esc drops them). Esc or a click outside closes it. Each question is
  one headless Haiku run, shown in the usage breakdown as "questions".
- **The map.** At the bottom of the menu: every zone and card, each card
  in its status's color, the focused card outlined, and a white box for
  what the canvas shows, with the zoom. Click it to glide there, or drag
  to move the view.

- **Matching wex, detail by detail.** These match the prototype:
  - Canvas: zone labels show only the square and name. Notifications, the
    + button and the dock are flat in the wex palette. The dock sits at
    the bottom left, opposite the +, and opens up and to the right. The zoom meter is
    gone (the map shows the zoom). ⌃-scroll zooms over a focused card too.
    A zone with no name reads "Untitled". A new agent is called "worker 3"
    until it names itself.
  - Cards: short output sits at the bottom of the terminal. Text is a
    little heavier, rows are wex's height even if your config sets another,
    and the cursor is a 7×14 block with a dim gray outline when the card
    isn't focused. Classic windows keep your own rows and cursor.
  - Card bar: Prompt (Sharpen) starts on for new Claude terminals; when off,
    its wand has a slash. The bar's tooltips, the model menu's apostrophe,
    lowercase "k" for context, "MB"/"GB" for memory and each pill's own icon
    match wex. Pills in bar editing scale with the zoom.
  - Card header and tasks: tooltips on the fold button, helper rows and
    status marks. Folding helpers folds the task rows too. The task view
    opens without a fade. A stuck row keeps its amber under the pointer.
    Smoke stops above the header line and is gone with Reduce Motion.
  - Side menu: helper tabs aren't listed as their own rows. A row's wait
    time matches its card. Pointing-hand and I-beam pointers and focus
    rings as in wex. On the canvas the pointer stays a plain arrow and turns
    into a closed hand only while you drag to pan. The zone page scrolls to the top, wraps a long title
    and keeps room for the branch while it loads.
  - Top: the search box draws its placeholder and caret in wex's colors,
    the toast is 33pt and wraps, flashes shrink into the edge, and the
    title-bar plate fits the logo.

- **Templates in the dock.** A third dock icon, Templates, lays out the
  canvas for you: Rows (a zone per row, terminals left to right), Columns
  (a zone per column, terminals top to bottom) or Grid. The popup shows
  your own canvas as it will look before anything moves. "This zone"
  arranges only the zone you're in, and says so when it can't grow
  without covering another. Zones go by name and terminals in side-menu
  order; only places and zone sizes change. ⌘Z puts it all back, and the
  canvas glides to show the result.

### Gemini (from Core)

- Gemini terminals (the Antigravity CLI, `agy`) show when Gemini works, its
  steps and when it's done, and get the zone's brief. New Gemini terminals
  start on Neon. Resume keeps Gemini's model and permission flags, and the
  new-terminal permission levels map to Gemini's modes.
- Codex now also gets the zone's brief and the handoff's notes after a tool
  step.

## What it installs

- **Hooks.** Claude's PermissionRequest (it prints nothing, so it never
  answers for you), StopFailure and PostCompact; Codex's SessionStart,
  PreToolUse and Interrupt. Connect again once from the "isn't connected"
  bubble, and Codex asks you to trust its new hooks once.
- **Skills.** The two Wex skills (open-terminal and close-check) with
  clearer descriptions; open-terminal now uses `wex +open-terminal`.
- **Commands for agents.** `wex +ticket show <key>`,
  `wex +ticket add … --after <key>`, `wex +open-terminal`,
  `wex +visual <file>`.
