import type { Register } from 'claude-code'
import { card, line, lines, mood, past, took, tone, type Call, type Line, type Mood, type Past, type Tone } from './steps.ts'

// Wex's turn view. Between your request and the answer, each step of
// Claude's shows as one plain line: its own description or the file's name,
// and a word only when something needs an eye. Commands, diffs and output
// stay behind ctrl+o.
// It only draws rows: it never touches the reply as it streams, the tools or
// what Claude remembers, so a fault here costs a plain row and nothing else.

// The engine's own drawing says more, or asks you something.
const UNTOUCHED = new Set(['AskUserQuestion', 'ExitPlanMode', 'TodoWrite'])

// How Claude is asked to describe its steps: the line shows its words, so
// they say why as well as what. A session that leaves one description out
// leaves them all out, so it says "from the first".
const DESCRIBE = `The user follows your work in Wex, which shows each of your tool calls as one line: the call's \`description\`. Give every Bash call a description, from the first one on: the step, a comma, then the reason in a few words. At most 70 characters, plain words, no paths or flags. For example: "Run the login tests, to see if the fix holds".`

// Whether this is a Wex pane with the view on: asked once before the first
// row, as a resumed conversation draws before its session starts, then again
// as each turn starts.
let isOn = false
let asked: Promise<void> | undefined
// How each row was first drawn. It stays that way: changing a row's height
// once it scrolled off makes Claude Code print the conversation again.
const isOurs = new Map<string, boolean>()
// Turns so far, each call's turn, and each turn's calls: rows are drawn again
// on a resize or a resume, and an old one must not join this turn.
let turns = 0
const turnOf = new Map<string, number>()
const pasts = new Map<number, Map<string, Past>>()
// The messages seen, yours and Claude's, and those of Claude's a step
// followed: notes on the way, not the answer.
const texts = new Set<string>()
const notes = new Set<string>()
let latest: string[] = []
// The first step right under your request has a blank line above it.
let isFresh = false
const openers = new Set<string>()
// How long each call ran, timed here: Claude Code doesn't say.
const times = new Map<string, number>()
// When each running call started, and the clock that turns their fidgets.
const starts = new Map<string, number>()
let ticking: { cancel(): void } | undefined
// A row still being written drew since the last tick: the clock keeps turning.
let pendingDrawn = false
const WRITING = ['•··', '·•·', '··•', '·•·']
const FIDGET = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏']

async function look($: any) {
  // Panes carry WEX_*, and ones from before the rename only LOSTTY_*. The
  // app's data folder is Wex's once it exists, else Lostty's.
  const [wex, lostty, home, info] = await Promise.all([$.env.get('WEX_SURFACE'), $.env.get('LOSTTY_SURFACE'), $.env.get('HOME'), $.session.info()])
  const pane = wex || lostty
  isOn = Boolean(pane && home) && !info?.isScreenReader
    && !(await $.fs.exists(`${await support($, home)}/turn-view/off`))
}
async function support($: any, home: string): Promise<string> {
  const wex = `${home}/Library/Application Support/Wex`
  return (await $.fs.exists(wex)) ? wex : `${home}/Library/Application Support/Lostty`
}
async function draws($: any, e: any, id: string): Promise<boolean> {
  if (e.surface !== 'terminal' || e.props.isExpanded) return false
  if (!isOurs.has(id)) {
    await (asked ??= look($).catch(() => undefined))
    isOurs.set(id, isOn)
  }
  return isOurs.get(id)!
}

// A step came: the text before it was a note.
function stepped($: any, all: Call[]) {
  const isNew = all.some(c => !turnOf.has(c.id))
  for (const call of all) {
    const turn = turnOf.get(call.id) ?? turns
    turnOf.set(call.id, turn)
    if (!pasts.has(turn)) pasts.set(turn, new Map())
    pasts.get(turn)!.set(call.id, past(call))
  }
  if (!isNew) return
  if (isFresh) openers.add(all[0]!.id)
  isFresh = false
  if (!latest.length) return
  for (const id of latest) notes.add(id)
  latest = []
  $.ui.invalidate('ui.render')
}

// The turn's calls before `id`, for telling a second failure from a first.
function before(id: string): Past[] {
  const own = [...(pasts.get(turnOf.get(id) ?? turns) ?? [])]
  return own.slice(0, own.findIndex(([other]) => other === id)).map(([, p]) => p)
}

// A step that needs no eye: the theme's darker grey, under Claude's own words.
const QUIET = 'subtle'
// Each kind of tag's color (tone in steps.ts).
const TONES: Record<Tone, string> = { risky: 'error', window: 'warning', agent: '#B48CFF', made: '#6FB6FF' }
const MOODS: Record<Mood, string> = { broke: 'error', refused: 'warning', cut: '#FF9F5A', live: '#5ED1C3' }

function tick($: any) {
  ticking ??= $.clock.every(100, () => {
    if (!starts.size && !pendingDrawn) {
      ticking?.cancel()
      ticking = undefined
    }
    pendingDrawn = false
    $.ui.invalidate('ui.render')
  })
}

async function draw($: any, e: any, all: Line[], isOpener: boolean, calls: Call[] = []) {
  const { Box, Text } = $.ui.resolve(e)
  const isWriting = all.some(l => l.isPending)
  if (isWriting) {
    pendingDrawn = true
    tick($)
  }
  const now = isWriting || all.some(l => l.since !== undefined) ? await $.clock.now() : 0
  const rows = all.map(l => {
    // A fidget says it runs, so the word needn't.
    if (l.since !== undefined && l.state === 'running') l = { ...l, state: undefined }
    const label = l.isPending
      ? Text({ color: QUIET, children: WRITING[Math.floor(now / 150) % WRITING.length] })
      : Text({ color: l.heed || l.isLoud ? 'text' : QUIET, children: l.isRaw ? `$ ${l.label}` : l.label })
    const tail = [
      ...(l.heed ? ['  ', Text({ color: TONES[tone(l.heed)], children: l.heed })] : []),
      ...(l.aside ? ['  ', Text({ color: QUIET, children: l.aside })] : []),
      ...(l.state ? ['  ', Text({ color: mood(l.state) ? MOODS[mood(l.state)!] : QUIET, bold: Boolean(l.isLoud), children: l.state })] : []),
    ]
    return Box({
      flexDirection: 'column',
      children: [
        Box({
          flexDirection: 'row',
          children: [
            Box({ width: 4, flexShrink: 0, children: Text({ color: l.heed ? TONES[tone(l.heed)] : QUIET, children: l.heed ? '  ▎' : ' ' }) }),
            // One line always: the words are cut to the row, the state kept.
            Box({ flexShrink: 1, children: Text({ wrap: 'truncate-end', children: [label] }) }),
            ...(tail.length ? [Box({ flexShrink: 0, children: Text({ children: tail }) })] : []),
            // Its time, at the right edge.
            ...(l.since !== undefined
              ? [Box({ flexGrow: 1 }), Box({ flexShrink: 0, marginLeft: 2, children: Text({ color: QUIET, children: `${FIDGET[Math.floor(now / 100) % FIDGET.length]} ${took(Math.max(0, now - l.since))}` }) })]
              : l.ms !== undefined ? [Box({ flexGrow: 1 }), Box({ flexShrink: 0, marginLeft: 2, children: Text({ color: QUIET, children: took(l.ms) }) })] : []),
          ],
        }),
        ...(l.why ? [Box({ marginLeft: 6, children: Text({ color: 'error', maxLines: 2, children: l.why }) })] : []),
      ],
    })
  })
  const cards = calls.map(card).filter((c): c is string => Boolean(c)).map(c => drawCard(Box, Text, c))
  return Box({ flexDirection: 'column', marginTop: isOpener ? 1 : 0, children: [...rows, ...cards] })
}

// The card's colors: as the pin draws its marks.
const INK = { accent: '#D97757', done: '#7FD39B', waiting: '#E8C070', idea: '#8FB4FF', grey: '#908A97', faint: '#625C69' }
// The queue's marks too: working ▸, next ◦, waiting on you !.
const MARK_INK: Record<string, string> = { '✓': INK.done, '◐': INK.waiting, '○': INK.idea, '▸': INK.accent, '◦': INK.grey, '!': INK.waiting }

// `wex +card`'s plain lines, colored by what each is: the title, the header,
// a row (its area bold, its state by its mark), or the closing lines.
function drawCard(Box: any, Text: any, card: string) {
  const paint = (row: string, index: number) => {
    const title = index === 0 ? row.match(/^● (.*?)(  .*)?$/) : null
    if (title) return [Text({ color: INK.accent, children: '● ' }), Text({ bold: true, children: title[1] }), Text({ color: INK.faint, children: title[2] ?? '' })]
    if (index === 2) return [Text({ color: INK.grey, children: row })]
    const label = row.match(/^(  )(Good fits:|Next:)(.*)$/)
    if (label) return [label[1], Text({ color: INK.grey, children: label[2] }), label[3]]
    const item = row.match(/^(  )(\S.*?)(\s{2,})(.*?)(\s{2,})([✓◐○▸◦!])( .*)$/)
    if (item) return [item[1], Text({ bold: true, children: item[2] }), item[3], item[4], item[5], Text({ color: MARK_INK[item[6]!], children: item[6]! + item[7]! })]
    return [row || ' ']
  }
  return Box({ flexDirection: 'column', marginTop: 1, marginLeft: 2, children: card.split('\n').map((row, i) => Text({ children: paint(row, i) })) })
}

const callOf = (p: any): Call => ({
  id: String(p.tool_use_id ?? ''), tool: p.tool, input: p.input, output: p.output,
  isRunning: p.isRunning, isErrored: p.isErrored, isInterrupted: p.isInterrupted, ms: times.get(String(p.tool_use_id ?? '')), since: starts.get(String(p.tool_use_id ?? '')),
  isPending: !starts.has(String(p.tool_use_id ?? '')) && !times.has(String(p.tool_use_id ?? '')) && p.output === undefined && !p.isErrored && !p.isInterrupted,
})

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await (asked = look($).catch(() => undefined))
    return next(e)
  })
  on('turn.start', async ($, e, next) => {
    if (!(e as any).agentId) {
      turns += 1
      latest = []
      await (asked = look($).catch(() => undefined))
    }
    return next(e)
  })
  on('prompt.compose', async ($, e, next) => {
    const result = await next(e)
    if (!isOn) return result
    return { sections: [...result.sections, { id: 'lostty-turn-view:describe', text: DESCRIBE, scope: 'session' as const }] }
  })

  // Times each call. Only reads the clock: the call runs as it would.
  on('tool.call', async ($, e, next) => {
    const id = e.tool_use_id, start = id ? await $.clock.now().catch(() => undefined) : undefined
    if (id && start !== undefined) {
      starts.set(id, start)
      tick($)
    }
    try {
      return await next(e)
    } finally {
      if (id && start !== undefined) {
        starts.delete(id)
        const end = await $.clock.now().catch(() => undefined)
        if (end !== undefined) times.set(id, end - start)
        $.ui.invalidate('ui.render')
      }
    }
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'UserMessage' }, async ($, e, next) => {
    if (!texts.has(e.requestId)) {
      texts.add(e.requestId)
      isFresh = true
      latest = []
    }
    // "Background command … completed": Wex's task rows say so, and
    // Claude is told whether it's drawn or not.
    if (e.props.origin?.kind === 'task-notification' && (await draws($, e, e.requestId))) return $.ui.resolve(e).Box({})
    return next(e)
  })
  on('ui.render', { component: 'ToolUse' }, async ($, e, next) => {
    const call = callOf(e.props)
    if (UNTOUCHED.has(call.tool) || !(await draws($, e, call.id))) return next(e)
    stepped($, [call])
    return draw($, e, [line(call, before(call.id))], openers.has(call.id), [call])
  })
  on('ui.render', { component: 'ToolGroup' }, async ($, e, next) => {
    const { calls } = e.props
    if (!(await draws($, e, calls[0]?.tool_use_id ?? e.requestId))) return next(e)
    // Only thinking: "Thought for 2s" says nothing you need.
    if (!calls.length) return $.ui.resolve(e).Box({})
    const own = calls.map(callOf)
    stepped($, own)
    return draw($, e, lines(own, before(own[0]!.id)), openers.has(own[0]!.id), own)
  })
  on('ui.render', { component: 'ToolResult' }, async ($, e, next) => {
    if (UNTOUCHED.has(e.props.tool) || !(await draws($, e, e.props.tool_use_id))) return next(e)
    return $.ui.resolve(e).Box({})
  })
  on('ui.render', { component: 'ToolProgress' }, async ($, e, next) => ((await draws($, e, e.props.tool_use_id)) ? $.ui.resolve(e).Box({}) : next(e)))

  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    if (!(await draws($, e, e.requestId))) return next(e)
    if (!notes.has(e.requestId)) {
      if (!texts.has(e.requestId)) latest.push(e.requestId)
      texts.add(e.requestId)
      isFresh = false
      return next(e)
    }
    const { Box, Markdown, Text } = $.ui.resolve(e) as any
    // The mark Claude Code puts on its own shortened notes stays.
    return Box({ flexDirection: 'column', marginTop: 1, marginLeft: 2, children: [
      Markdown({ text: e.props.text.trim() }), ...(e.props.isSummary ? [Text({ color: 'inactive', children: '· shortened by Claude Code' })] : []),
    ] })
  })

  // "bypass permissions on (shift+tab to cycle) · esc to interrupt": the
  // same every turn. A hint to act on now ("Press Ctrl-C again to exit",
  // "! for bash mode") still shows; shift+tab and esc still work.
  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    if (e.props.isShellMode || /again|press|confirm/i.test(e.props.hint) || !(await draws($, e, 'prompt-hint'))) return next(e)
    return $.ui.resolve(e).Box({})
  })
  // "Cogitated for 7s": the pin under the terminal keeps the turn's time.
  on('ui.render', { component: 'TurnDuration' }, async ($, e, next) => {
    // Waiting on its agents: Claude Code says for how many.
    if (e.props.waitingFor || !(await draws($, e, e.requestId))) return next(e)
    return $.ui.resolve(e).Box({})
  })
}
