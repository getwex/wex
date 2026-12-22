// What one tool call says on its line: the step in plain words, and a word
// when something needs an eye.

import { masked } from './mask.ts'
import { parts, runKind, verdict, type Verdict } from './verdict.ts'

export type Call = {
  id: string
  tool: string
  input: any
  output?: unknown
  isRunning: boolean
  isErrored: boolean
  isInterrupted: boolean
  // How long it ran, once it ended in this session.
  ms?: number
  // When it started, while it runs.
  since?: number
  // Claude is still writing it: it hasn't started.
  isPending?: boolean
}

export type Line = {
  // The step, in Claude's words or the file's name.
  label: string
  // Claude gave no words for a command, so `label` is the command itself.
  isRaw?: boolean
  // What reaches past the code: "deletes src/old", "your phone".
  heed?: string
  // "pushes my-branch": said quietly.
  aside?: string
  // "running", "started", "failed", "refused", "stopped", "exit 1".
  state?: string
  // It failed twice in a row, or on something that left the Mac. Most first
  // failures pass on the next try, so they stay quiet.
  isLoud?: boolean
  // The line that says what went wrong, when it is loud.
  why?: string
  // How long the step ran, for the time at the row's end.
  ms?: number
  // When it started, while it runs: a fidget and the time so far.
  since?: number
  // Claude is still writing the command, its words not come yet.
  isPending?: boolean
}

const name = (path: unknown) => String(path ?? '').replace(/\/+$/, '').split('/').pop() || ''
const oneLine = (text: unknown) => String(text ?? '').replace(/\s+/g, ' ').trim()
const host = (url: unknown) => String(url ?? '').replace(/^\w+:\/\//, '').split(/[/:?#]/)[0] ?? ''

/// What a command or tool does that the owner would want to notice. Read
/// from the command alone, so the list is partial: a delete inside a script
/// it runs isn't seen.
export function heed(tool: string, input: any): string | undefined {
  if (tool === 'Agent' || tool === 'Task') return 'starts an agent'
  if (tool === 'Workflow') return 'starts agents'
  if (tool === 'Artifact') return !input?.action || input.action === 'publish' ? 'publishes a page' : undefined
  if (tool.startsWith('mcp__')) {
    if (/artifacts__(?:publish_\w+|edit_version)$/.test(tool)) return 'publishes a page'
    if (/stripe/i.test(tool) && !/list|get|search|fetch|retrieve|read/i.test(tool)) return 'spends money'
    if (/delete|remove/i.test(tool)) return 'deletes'
    if (/(?:slack|gmail|mail).*(?:send|post|reply)/i.test(tool)) return 'sends a message'
    if (/publish|deploy/i.test(tool)) return 'publishes'
    return undefined
  }
  if (tool === 'Read') return SECRETS.test(String(input?.file_path)) ? 'reads a key' : undefined
  if (tool !== 'Bash') return undefined
  const command = String(input?.command ?? ''), found = new Set<string>()
  // `psql -h host` names a computer: -h asks for help only at the end.
  const isHelp = (rest: string) => {
    const args = split(rest).slice(1).filter(w => !/^\d?>/.test(w))
    return args.includes('--help') || args.includes('--dry-run') || (args.at(-1) === '-h' && args.slice(0, -1).every(w => /^[a-z][\w-]*$/.test(w)))
  }
  for (const { word, rest, folder } of runs(command)) {
    if (isHelp(rest)) continue
    const git = word === 'git' ? rest.replace(/^git (?:-[Cc] \S+ )*/, '') : ''
    const gone = /^(?:rm|trash|unlink)$/.test(word) ? removed(rest, folder) : []
    if (gone.length) found.add(`deletes ${brief(gone[0]!)}${gone.length > 1 ? ` and ${gone.length - 1} more` : ''}`)
    const isOwn = isScratch(folder) || (/^worktree remove/.test(git) && isScratch(git)) || /^(?:rm|trash|unlink)$/.test(word)
    if (/^push .*--delete/.test(git) || (word === 'curl' && /-X ?DELETE\b/.test(rest))) found.add('deletes')
    if (!isOwn && (/^(?:reset .*--hard|clean -\w*f|branch (?:-\w+ )*-D|worktree remove|stash (?:drop|clear)|checkout (?:-f|.*-- )|restore (?!--staged))/.test(git)
      || (word === 'mv' && /\/\.Trash\b/.test(rest)) || (word === 'find' && / -delete\b/.test(rest) && !isScratch(rest))
      || (word === 'xargs' && /^xargs (?:-\S+ )*(?:rm|trash)\b/.test(rest)))) found.add(word === 'git' ? `deletes: git ${git.split(/\s+/).slice(0, 3).join(' ')}` : 'deletes')
    if (/^(?:xcrun )?simctl (?:delete|erase)\b/.test(rest)) found.add('deletes')
    if (/^push\b/.test(git) && / (?:--force|-f\b)/.test(git)) found.add('force-pushes')
    else if (/^push\b/.test(git) && !/--delete/.test(git) && !branch(git)) found.add('pushes')
    // `pkill -f` ends a script or a server of Claude's own nearly every time.
    const stopped = rest.match(/^(?:pkill|killall) (?!.*(?:-\w*f\b|\/))(?:-\S+ )*["']?([\w. -]+)/)?.[1] ?? rest.match(/(?:application|app) \\?["']([^"'\\]+)\\?["'] to quit/)?.[1]
    if (stopped && !isScratch(stopped) && !/\/build\//.test(stopped)) found.add(`stops ${name(stopped.trim()).replace(/\.app$/, '')}`)
    if (!/\bTMUX_TMPDIR=/.test(command) && /^tmux (?!.*-L (?!lostty\b)).*\bkill-(?:server|session|pane|window)\b/.test(rest)) found.add('stops a terminal')
    if (word === 'ssh') found.add('another computer')
    if (/^(?:psql|sqlite3|supabase|wrangler)$/.test(word) && /\b(?:DROP TABLE|TRUNCATE|DELETE FROM)\b/i.test(rest)) found.add('deletes')
    if (/devicectl device (?:(?:un)?install|process launch|copy to)/.test(rest) || /^(?:ios-deploy|ship-(?:ios|phone)\.sh)$/.test(word)) found.add('your phone')
    if (word === 'install.sh' || /^(?:brew (?:un)?install|brew upgrade|(?:npm|pnpm) (?:i|install|add) (?:-g|--global)|pipx? install)\b/.test(rest)) found.add('installs')
    if (/^(?:fly|flyctl|vercel|wrangler|netlify|supabase)\b.*\b(?:deploy|--prod|db push|secrets set|publish)\b|^(?:npm|pnpm) (?:publish|run deploy)|^gh (?:release|repo|pr|issue) (?:create|edit|merge|delete)/.test(rest)) found.add('publishes')
    if ((word === 'open' && !/ -\w*g\b|--background/.test(rest)) || (word === 'osascript' && /activate|keystroke|key code|click/.test(rest)) || ((word === 'wex' || word === 'lostty') && /\+(?:visual|open)(?!-terminal)/.test(rest))) found.add('opens a window')
    if ((word === 'wex' || word === 'lostty') && /\+open-terminal\b/.test(rest)) found.add('starts an agent')
    if (/^security (?:find-\w+-password|dump-keychain|export|add-|delete-)|^op (?:read|item)|^(?:gh|fly|vercel|stripe|npm|gcloud|supabase) (?:auth )?login\b/.test(rest) || (/^(?:cat|head|tail|sed|less|source|grep|awk|\.)$/.test(word) && SECRETS.test(rest))) found.add('reads a key')
    if (/^stripe (?:\w+ (?:create|update|delete|cancel|refund|capture|confirm|pay)|post|delete)\b/.test(rest)) found.add('spends money')
  }
  return found.size ? [...found].join(', ') : undefined
}

/// A tag's color: red for what can't be undone, yellow for what opens on
/// your screen, purple for more agents, blue for what is made or put out.
export type Tone = 'risky' | 'window' | 'agent' | 'made'
export function tone(heed: string): Tone {
  if (/deletes|force-pushes|spends money|reads a key|stops /.test(heed)) return 'risky'
  if (/opens a window/.test(heed)) return 'window'
  if (/starts (?:an )?agents?/.test(heed)) return 'agent'
  return 'made'
}

/// How a step ended, as a color: red broke, amber someone said no, orange cut
/// off, teal still going.
export type Mood = 'broke' | 'refused' | 'cut' | 'live'
export function mood(state: string): Mood | undefined {
  if (state === 'failed' || /^exit \d/.test(state)) return 'broke'
  if (state === 'refused') return 'refused'
  if (state === 'stopped') return 'cut'
  if (state === 'started' || state === 'running') return 'live'
  return undefined
}

/// "pushes my-branch": worth a word, but not an alarm, as Claude does it a
/// dozen times a day. A bare push may be main's, so that one is `heed`.
function pushed(call: Call): string | undefined {
  if (call.tool !== 'Bash') return undefined
  for (const { word, rest } of runs(String(call.input?.command ?? ''))) {
    const git = word === 'git' ? rest.replace(/^git (?:-[Cc] \S+ )*/, '') : ''
    if (/^push\b/.test(git) && !/ (?:--force|-f\b|--delete)/.test(git) && branch(git)) return `pushes ${branch(git)}`
  }
}
// The branch "git push origin my-branch" names, unless it's the main one.
function branch(git: string): string | undefined {
  const [, ref] = git.split(/\s+/).slice(1).filter(w => !/^-|^\d?>/.test(w))
  const to = ref?.replace(/^.*:/, '').replace(/^refs\/heads\//, '')
  return to && !/^(?:main|master|HEAD)$/.test(to) ? to : undefined
}

type Run = { word: string; rest: string; folder: string }
// Each program a command runs, looking through what only wraps one (a build
// slot, `zsh x.sh`, `sh -c '…'`), with variables filled in as they stand
// there and the folder it runs in, as far as the command says.
function runs(command: string, inFolder = '', depth = 0): Run[] {
  const vars = new Map<string, string>()
  // A path with a space stays one word; a program with its options doesn't.
  const fill = (t: string) => t.replace(/\$\{?(\w+)\}?/g, (whole, key, i) => {
    const value = vars.get(key) ?? whole
    return i && /^[~/]/.test(value) ? value.replace(/(?<!\\) /g, '\\ ') : value
  })
  const out: Run[] = []
  let folder = inFolder
  for (const [program, raw] of parts(command, true)) {
    if (program === '=') {
      const at = raw.indexOf('='), value = fill(raw.slice(at + 1).replace(/^["']|["']$/g, ''))
      // Set from what another command prints: not known here.
      if (!value || /\$$|\$\(|`/.test(value)) vars.delete(raw.slice(0, at))
      else vars.set(raw.slice(0, at), value)
      continue
    }
    let rest = fill(raw).replace(/^\S*-slot .*? -- /, '')
    const script = rest.match(/^\S*\b(?:ba|z)?sh (?:-\w+ )*-\w*c (["'])([\s\S]*)\1/)
    if (script && depth < 3) {
      out.push(...runs(script[2]!, folder, depth + 1))
      continue
    }
    rest = rest.replace(/^(?:ba|z)?sh (?:-\w+ )*(?=\S*\.sh\b)/, '')
    const word = name(rest.split(/\s+/)[0])
    if (word === 'cd') {
      const to = split(rest)[1] ?? ''
      folder = /^[/~$]/.test(to) ? to : `${folder}/${to}`
    } else if (word) out.push({ word, rest, folder })
  }
  return out
}
// A command's words, whole inside quotes or after a backslash.
const split = (command: string) => (command.match(/(?:"[^"]*"|'[^']*'|\\.|[^\s"'\\])+/g) ?? []).map(w => w.replace(/["']|\\(?=.)/g, ''))

const SECRETS = /(?:^|[\s/])\.env(?!\.example)(?:\.\w+)?\b|\.p8\b|\bid_(?:rsa|ed25519)\b|credentials\.json/
// A delete in these clears Claude's own trial files: not worth a mark.
const SCRATCH = /\/tmp\/|scratchpad|DerivedData|\.zig-cache|node_modules|\/var\/folders|\.build\b|__pycache__|\/Library\/Caches\/|\$\{?(?:TMP|TMPDIR|SCRATCH)\b/
const isScratch = (path: string) => SCRATCH.test(`${path}/`) && !/\.\.(?:\/|$)/.test(path)
function removed(command: string, folder: string): string[] {
  return split(command).slice(1).filter(w => w && !/^-|^\d?>|^\/dev\/null$/.test(w)
    && !isScratch(/^[/~$]/.test(w) ? w : `${folder}/${w}`)
    // A variable the command doesn't set is nearly always Claude's own.
    && !/^\$(?!\{?(?:HOME|PWD)\b)/.test(w))
}
// "~/Library/Preferences/com.x.plist", and a long one by its ends.
function brief(path: string): string {
  const short = path.replace(/^(?:\$\{?HOME\}?|\/Users\/[^/]+)(?=\/)/, '~')
  return short.length > 44 ? `${short.split('/').slice(0, 2).join('/')}/…/${name(short)}` : short
}

/// A command with no description, without the folder and the variables it
/// opens with, and long paths by their last part: what it does fits the row.
function tidy(command: string): string {
  let rest = oneLine(command), last
  do {
    last = rest
    rest = rest.replace(/^(?:cd (?:"[^"]*"|'[^']*'|\S+)(?: 2>\S+)?|(?:export )?\w+=(?:"[^"]*"|'[^']*'|\$\([^)]*\)|[^\s;&]*)) ?(?:&&|;) ?/, '')
  } while (rest !== last && rest)
  return masked((rest || oneLine(command)).replace(/(?:~|\/(?:Users|private|opt|tmp))\/[^\s'";|]*\/([^\s/'";|]+)/g, '…/$1')).slice(0, 120)
}

function words(call: Call): { label: string; isRaw?: boolean } {
  const i = call.input ?? {}
  const is = (label: string) => ({ label: masked(label) })
  switch (call.tool) {
    case 'Bash': {
      const said = oneLine(i.description)
      return said ? is(short(masked(said))) : { label: tidy(String(i.command ?? '')), isRaw: true }
    }
    case 'Read': return is(`Read ${name(i.file_path)}`)
    case 'Edit': case 'MultiEdit': return is(`Edit ${name(i.file_path)}`)
    case 'Write': return is(`Write ${name(i.file_path)}`)
    case 'NotebookEdit': return is(`Edit ${name(i.notebook_path)}`)
    case 'Grep': return is(`Search for “${oneLine(i.pattern)}”${i.path ? ` in ${name(i.path)}` : ''}`)
    case 'Glob': return is(`Find files named ${oneLine(i.pattern)}`)
    case 'WebSearch': return is(`Search the web for “${oneLine(i.query)}”`)
    case 'WebFetch': return is(`Read ${host(i.url)}`)
    case 'Task': case 'Agent': return is(`Agent: ${oneLine(i.description)}`)
    case 'Skill': return is(`Use the ${oneLine(i.skill)} skill`)
    case 'SendMessage': return is(oneLine(i.summary) || 'Send a message')
    case 'ToolSearch': return is('Look up a tool')
    case 'Artifact': return is(!i.action || i.action === 'publish' ? `Publish a private page: ${oneLine(i.title) || oneLine(i.label) || name(i.file_path) || 'untitled'}` : `Pages: ${oneLine(i.action).replace(/_/g, ' ')}`)
    case 'ScheduleWakeup': return is(`Wait, then check again${i.reason ? `: ${oneLine(i.reason)}` : ''}`)
  }
  const said = oneLine(i.description)
  if (said) return is(said)
  if (/chrome|browser|computer/i.test(call.tool)) return is(`Use the browser${i.action ? `: ${oneLine(i.action).replace(/_/g, ' ')}` : ''}`)
  // "mcp__server__list_files" → "List files"
  const plain = call.tool.replace(/^mcp__.*__/, '').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_-]+/g, ' ').toLowerCase().trim()
  return is(plain.charAt(0).toUpperCase() + plain.slice(1))
}

// What `wex +card` printed (the wex-what-i-know and wex-queue skills): its
// card, shown whole under the row, as the owner asked for it.
export function card(call: Call): string | undefined {
  if (call.tool !== 'Bash' || !/(?:\bwex|WEX_BIN\}?"?)\s+\+card\b/.test(String(call.input?.command ?? ''))) return undefined
  const out = text(call.output).trimEnd()
  return out.startsWith('● ') ? out : undefined
}

const text = (output: unknown): string => {
  if (typeof output === 'string') return output
  const o = output as any
  if (!o || typeof o !== 'object') return ''
  return [o.stdout, o.stderr].filter(t => typeof t === 'string' && t).join('\n')
}

// Steps that leave the Mac or change the owner's things: an error line from
// any tool counts there, whatever Claude Code or a pipe made of it.
const OUTWARD = /pushes|publishes|installs|your phone/
const reaches = (call: Call) => `${heed(call.tool, call.input) ?? ''} ${pushed(call) ?? ''}`

export function judged(call: Call): Verdict {
  if (call.isRunning) return { state: 'running' }
  const fields = call.output && typeof call.output === 'object' ? (call.output as any) : {}
  const v = verdict({ tool: call.tool, command: String(call.input?.command ?? ''), output: text(call.output), isError: call.isErrored, isInterrupted: call.isInterrupted, fields })
  if (v.state !== 'fine' || !OUTWARD.test(reaches(call))) return v
  const error = text(call.output).split('\n').find(l => /^\s*(?:\S+: )?(?:error|fatal)\b:? /i.test(l))
  return error ? { state: 'failed', why: error.trim().slice(0, 400) } : v
}

// A crash's last line says why, not its first; a compiler's file needs no
// folders before it.
function reason(call: Call, why: string | undefined): string {
  const crash = /^Traceback/.test(why ?? '') ? text(call.output).split('\n').findLast(l => /^[\w.]*(?:Error|Exception|Exit|Interrupt)\b/.test(l)) : undefined
  return masked(oneLine(crash ?? why).replace(/(?:\/[^\s/:]+)+\/(?=[^\s/:]+:\d+)/, '')).slice(0, 160)
}

/// What a call is a run of, so the next one can be told a second try.
const kindOf = (call: Call) =>
  (call.tool === 'Bash' ? runKind(String(call.input?.command ?? '')) : undefined) ?? `${call.tool} ${words(call).label}`

/// All a later step needs to know of this one.
export type Past = { kind: string; isFailed: boolean }
export const past = (call: Call): Past => ({ kind: kindOf(call), isFailed: judged(call).state === 'failed' })

/// `before`: the turn's calls so far, oldest first.
export function line(call: Call, before: Past[] = []): Line {
  // The command comes before its words: until they do, no "$ command".
  if (call.isPending && call.output === undefined && words(call).isRaw) return { label: '', isPending: true }
  const v = judged(call)
  const base: Line = { ...words(call), heed: heed(call.tool, call.input), aside: pushed(call), ms: call.ms, since: call.since }
  const isAgent = call.tool === 'Agent' || call.tool === 'Task'
  switch (v.state) {
    case 'running': return { ...base, state: call.isRunning ? 'running' : 'started' }
    case 'failed': {
      const kind = kindOf(call)
      const isLoud = OUTWARD.test(reaches(call)) || before.findLast(p => p.kind === kind)?.isFailed
      return { ...base, state: 'failed', ...(isLoud ? { isLoud: true, why: reason(call, v.why) } : {}) }
    }
    case 'refused': return { ...base, state: 'refused' }
    case 'stopped': return { ...base, state: 'stopped' }
    case 'cant-tell': return { ...base, state: text(call.output).match(/^(?:Error: )?Exit code (\d+)/)?.[1]?.replace(/^/, 'exit ') }
  }
  // An agent in the background reports later, in a message of its own.
  return isAgent && (call.output as any)?.status === 'async_launched' ? { ...base, state: 'started' } : base
}

const READS = 4
/// A run of calls as lines: plain reads one after another share one.
export function lines(calls: Call[], before: Past[] = []): Line[] {
  const out: (Line & { reads?: string[] })[] = []
  const so = [...before]
  for (const call of calls) {
    const l = line(call, so)
    so.push(past(call))
    const last = out[out.length - 1]
    const isRead = call.tool === 'Read' && !l.state && !l.heed
    if (isRead && last?.reads) {
      const file = name(call.input?.file_path)
      if (!last.reads.includes(file)) last.reads.push(file)
      if (call.ms !== undefined) last.ms = (last.ms ?? 0) + call.ms
      if (call.since !== undefined) last.since = Math.min(last.since ?? call.since, call.since)
      const more = last.reads.length - READS
      last.label = `Read ${last.reads.slice(0, READS).join(', ')}${more > 0 ? ` and ${more} more` : ''}`
    } else out.push(isRead ? { ...l, reads: [name(call.input?.file_path)] } : l)
  }
  return out
}

/// "4m 32s", "48s", "1h 05m".
export function duration(ms: number): string {
  const s = Math.max(1, Math.round(ms / 1000))
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  return m < 60 ? `${m}m ${String(s % 60).padStart(2, '0')}s` : `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, '0')}m`
}

/// A step's time at its row's end: "0.4s", "12s", "4m 32s".
export const took = (ms: number) => (ms < 9950 ? `${(ms / 1000).toFixed(1)}s` : duration(ms))

/// "Build the app, to try it on a copy" → "Build the app". The reason is what
/// the live line in the pin shows while the step runs; kept in the terminal it
/// wraps the row and goes stale.
export const short = (label: string) => label.replace(/, (?:to|so|and see|before|because)\b.*$/, '')
