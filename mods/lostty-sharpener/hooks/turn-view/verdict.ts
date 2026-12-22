// Whether a step failed, read from what it printed. Claude's own error flag
// can't say: a failed build piped into `tail` comes back as a success, and
// most of what it flags is a search that found nothing. Measured on 113
// results it had never seen: 41 of 45 failures caught, 1 false alarm (Claude's
// flag: 5 caught, 14 false alarms).

export type State = 'fine' | 'running' | 'failed' | 'refused' | 'stopped' | 'found-nothing' | 'cant-tell'
export type Verdict = { state: State; why?: string }
export type Step = {
  tool: string
  command?: string
  // What the model read back, and the tool's own result fields.
  output?: string
  isError?: boolean
  isInterrupted?: boolean
  fields?: Record<string, any>
}

const LOOK = new Set('cat ls head tail wc stat file du df tree pwd which type ps uptime date echo printf printenv sysctl sw_vers whoami id lsof pgrep otool nm plutil mdls jq less diff cmp md5 shasum sqlite3 column cut sort uniq awk tr nl basename dirname true false test [ [[ sed strings xxd sips ffprobe identify read seq paste tee comm rev fold sleep cd export set source . local unset shift return break continue exit trap'.split(' '))
const SEARCH = new Set('grep rg egrep fgrep zgrep ugrep find ag fd mdfind xargs'.split(' '))
const KEYWORDS = /^(?:if|then|else|elif|fi|do|done|while|until|for|case|esac|in|!|\{|\}|time|sudo|nohup|exec|command|caffeinate|nice|env|timeout|gtimeout|perl)$/

/// The command as it runs: no heredoc bodies, no comments, and quoted text
/// kept aside, so what a command talks about isn't taken for what it does.
function bare(command: string, kept: string[]): string {
  return command
    .replace(/<<-?\s*(['"]?)(\w+)\1([^\n]*)\n[\s\S]*?\n\s*\2(?=\s|\)|$)/g, ' $3 HEREDOC')
    .replace(/'[^']*'|"(?:\\[\s\S]|[^"\\])*"/g, q => {
      if (/^["'][\w./$~{}-]+["']$/.test(q)) return q.slice(1, -1)
      kept.push(q)
      return `Q${kept.length - 1}Q`
    })
    .replace(/(^|\s)#[^\n]*/g, '$1')
}
/// Each simple command in order: its program, and all of it. Quoted text is
/// "Q" unless `isWhole`, which also gives each variable set on the way, as
/// ["=", "NAME=value"].
export function parts(command: string, isWhole = false): [string, string][] {
  const out: [string, string][] = [], kept: string[] = []
  for (const s of bare(command, kept).replace(/\d?>&\d|\\\n/g, ' ').split(/\|\||&&|[|;\n&]|\$\(|\(|\)|`/)) {
    const whole = (t: string) => t.replace(/Q(\d+)Q/g, (_, i) => (isWhole ? kept[Number(i)] ?? 'Q' : 'Q'))
    let w = s.trim().split(/\s+/).filter(Boolean)
    if (isWhole) for (const set of w.slice(w[0] === 'export' ? 1 : 0)) {
      if (!/^\w+=/.test(set)) break
      out.push(['=', whole(set)])
    }
    while (w[0] && (KEYWORDS.test(w[0]) || /^\w+\+?=/.test(w[0]) || /^-/.test(w[0]) || /^\d+$/.test(w[0]))) w = w.slice(1)
    if (!w[0]) continue
    const word = w[0].split('/').pop() ?? w[0]
    out.push([/^Q\d+Q$/.test(word) ? 'Q' : word, whole(w.join(' '))])
  }
  return out
}
const RUNS = {
  test: /\bswift test\b|\bzig (?:build )?test\b|--action test\b|skins-test|xcodebuild\b.*\btest(?:-without-building)?\b|\bpytest\b|\bunittest\b|\b(?:vitest|jest|mocha)\b|\bnode --test\b|\b(?:npm|pnpm|yarn|bun|deno) (?:run )?(?:\S+ )*?test\b|playwright test|cargo test|go test/,
  build: /\bxcodebuild\b|\bzig build\b|\bzig (?:ast-check|fmt)\b|\bswift (?:build|package)\b|\bswiftc\b|build\.nu|engine\.sh|\btsc\b|swiftlint|\b(?:npm|pnpm|yarn|bun) (?:run )?(?:-\S+ )*(?:build|lint|typecheck|check)\b|\beslint\b|\bbiome\b|xcodegen|cargo (?:build|check)|\bmake\b|sim-check|hb-slot|ship-ios|esbuild|vite build/,
  git: /\bgit (?:-C \S+ |-c \S+ )*(?:merge(?!-)|push|rebase|commit|cherry-pick|pull|stash|apply|checkout|switch|worktree (?:add|remove)|fetch|add|am|revert|tag|branch -)/,
  script: /(?:^|\s)(?:\.{0,2}\/|\$?\w*\/?)\S*\.(?:sh|py|mjs|cjs|js|ts|swift|nu|rb)\b|\b(?:python3?|node|swift|ruby|bun|deno|osascript|npx|bash|zsh|sh)\b/,
}
const kinds = (command: string) => {
  const p = parts(command), t = p.map((x) => x[1]).join(' ; ')
  const only = p.every(([w]) => LOOK.has(w) || SEARCH.has(w) || w === 'HEREDOC' || w === 'Q')
  const run = p.filter(([w]) => !LOOK.has(w) && !SEARCH.has(w)).map((x) => x[1]).join(' ; ')
  return { p, t, only, test: RUNS.test.test(run), build: RUNS.build.test(run), git: RUNS.git.test(run), script: RUNS.script.test(run) }
}

// A line that only quotes code, a search hit, a diff, a warning or a comment is not a result.
const QUOTE = /^\s*(?:\/\/|#(?! fail)|\*(?!\*)|--? |\+(?!-)|>|\||"|'|\d+[:-]|\S+\.\w+[-:]\d+[-:](?!\d+:))|\(warn\)|\bwarning:|matching errors|exit code 0 but produced|error: 0\b|\b0 (?:failed|errors?|failures?)\b(?!.*\b[1-9]\d* failed)/i
const FAIL = {
  test: /\*\* TEST(?: BUILD)? FAILED|^\s*✘ |Test run with .* failed|with [1-9]\d* (?:issue|failure)|\b[1-9]\d* (?:tests? )?(?:failed|failing)\b|^\s*# fail [1-9]|^not ok |^\s*FAIL(?:ED)?\b|^\s*[×✗] |Testing failed|run test .*failure|' failed:|AssertionError|^error: Exited|unexpected signal/,
  build: /\*\* (?:BUILD|ARCHIVE|TEST BUILD) FAILED|:\d+:\d+: error: |`- error: |\berror TS\d+|^\s*(?:fatal )?error: |\b[1-9]\d* errors?\b(?! that)|transitive failure|[1-9]\d* serious\b|✗ .*fail|^\s*FAILED\b|^npm (?:ERR!|error)|[Bb]uild failed|^make(?:\[\d+\])?: \*\*\* |linker command failed|The following build commands failed/,
  git: /^CONFLICT\b|Automatic merge failed|^fatal: (?!no upstream|not a git)|^error: (?:could not|failed to|pathspec|Your local|the branch|cannot)|! \[(?:remote )?rejected\]|^Aborting\b|needs merge$|^(?:UU|AA|DU|UD) \S/,
  script: /^Traceback \(most recent call last\)|^\w*(?:Error|Exception)\b.*: |^\s*FAIL(?:ED)?\b|: FAILED\b|\b[1-9]\d* (?:of \d+ )?(?:checks? )?failed\b|^\s*✗ |execution error: |^\S*: ?(?:line \d+: )?.*command not found|^error: |:\d+:\d+: error: |`- error: |^[\w.-]+\.py: error: |, [1-9]\d* wrong\b|✘ \[ERROR\]|token has expired/,
}
// Wrong whatever the command was: the shell or a tool could not read what it was given.
const BROKEN = /^(?:sed|awk|perl|jq|rg|grep|ugrep): .*(?:unterminated|unmatched|invalid|error\b|illegal)|^(?:\(eval\)|zsh|bash|\S+\.sh): ?(?:line )?\d*:? ?(?:command not found: \S+|parse error|syntax error|bad substitution)|^usage: git /
const PASS = /\*\* (?:TEST |BUILD |ARCHIVE |TEST BUILD )?SUCCEEDED|Test run with .* passed|\b\d+ passed\b(?!.*\b[1-9]\d* failed)|^\s*Tests\s+\d+ passed|^\s*# fail 0|^OK\b|Build complete!|All \w+ passed|\/\d+ steps succeeded(?!;.*failed)/
const REFUSED = /This (?:agent|session|command) is isolated|^(?:<tool_use_error>)?(?:Error: )?Permission (?:for|to) |<tool_use_error>(?:Blocked|Refused)|^Relay gate|denied by (?:a|the|your)|requires (?:explicit )?approval|doesn't want to (?:proceed|take)|user rejected|^[\w:]+ hook (?:error|blocked)|this message was kept inside|(?:Wex|Lostty) refused|hook (?:blocked|denied)|was blocked by|"verdict":"deny"/m
const SHELL_BROKE = /^Traceback \(most recent call last\)|SyntaxError|parse error near|command not found|bad substitution|Permission denied|execution error: |^fatal: |^error: |^\w*Error\b.*: |unmatched|syntax error|illegal option|unrecognized option|FAILED\b|^Node\.js v\d|\bfailed[.:]?$/m
const NOT_THERE = /no matches found|No such file or directory|does not exist|cannot access|not found/i

const trimmed = (output: string) => output.replace(/^(?:Error: )?Exit code \d+\n?/, '').replace(/\n?Shell cwd was reset to .*$/m, '').replace(/^\(Bash completed with no output\)$/m, '').trim()
// A later pass only clears a failure printed by the same runner.
const RUNNERS: [string, RegExp, RegExp][] = [
  ['xcode', /\*\* .*FAILED|Testing failed|' failed on '/, /\*\* .*SUCCEEDED/],
  ['swift', /^\s*✘ |Test run with .* failed/, /Test run with .* passed/],
  ['node', /# fail [1-9]|^not ok /, /^\s*# fail 0/],
  ['vitest', /^\s*[×✗] |^\s*FAIL\s+\S+\.test|Tests?\s+[1-9]\d* failed|Test Files\s+[1-9]/, /^\s*Tests\s+\d+ passed(?!.*failed)/],
  ['python', /^FAILED \(|^(?:FAIL|ERROR): test/, /^OK(?: \(|$)/],
  ['compile', /\berror: |error TS\d|linker command failed|^\s*FAILED\b(?=\s*$)/, /SUCCEEDED|Build complete!|Test run with .* passed|engine-ok/],
]
function failure(output: string, tables: RegExp[]): { bad: string; cleared: boolean } {
  const bad = new Map<string, { first: string; last: number }>()
  const passed = new Map<string, number>()
  output.split('\n').forEach((line, i) => {
    const l = line.replace(/\x1b\[[0-9;]*m/g, '').slice(0, 400)
    for (const [name, , ok] of RUNNERS) if (ok.test(l)) passed.set(name, i)
    const counted = /\bFAILED, \d+ of \d+|# fail [1-9]/.test(l)
    if (!counted && (QUOTE.test(l) || !tables.some((t) => t.test(l)))) return
    const runner = (RUNNERS.find(([, no]) => no.test(l)) || ['other'])[0]
    const seen = bad.get(runner)
    if (seen) seen.last = i
    else bad.set(runner, { first: l.trim(), last: i })
  })
  const open = [...bad].filter(([name, b]) => !((passed.get(name) ?? -1) > b.last))
  return { bad: open[0]?.[1].first ?? '', cleared: bad.size > 0 && !open.length }
}
/// What kind of run a command is, so the next one can be told a second try:
/// "build", "test", "git merge", a script by its name, or a program. None
/// for a script typed into the command: two of those have nothing in common.
export function runKind(command: string): string | undefined {
  const k = kinds(command)
  if (k.test) return 'test'
  if (k.build) return 'build'
  const run = k.p.find(([w]) => !LOOK.has(w) && !SEARCH.has(w) && w !== 'Q' && w !== 'HEREDOC')
  if (!run) return undefined
  const [word, rest] = run
  if (word === 'git') return rest.replace(/^git (?:-[Cc] \S+ )*/, 'git ').split(/\s+/).slice(0, 2).join(' ') + (/--continue/.test(rest) ? ' --continue' : '')
  if (/^(?:python[\d.]*|node|ruby|bun|deno|osascript|npx|(?:ba|z)?sh)$/.test(word)) return rest.match(/[\w.-]+\.(?:py|[mc]?js|ts|sh|zsh|swift|rb)\b/)?.[0]
  return word
}

export function verdict({ tool, command = '', output = '', isError = false, isInterrupted = false, fields = {} }: Step): Verdict {
  const is = (state: State, why?: string): Verdict => ({ state, why })
  if (isInterrupted || /^Cancelled: parallel/.test(output)) return is('stopped', 'you stopped it')
  if (isError && /doesn't want to (?:proceed|take)|user rejected/.test(output.slice(0, 1500))) return is('refused', 'you said no')
  if (isError && REFUSED.test(output.slice(0, 1500))) return is('refused', 'blocked before it ran')
  if (/^\[Request interrupted|^Interrupted\b/.test(output) || (fields.interrupted && isError)) return is('stopped', 'interrupted')
  if (isError && /^(?:Error: )?Exit code (?:130|137|143|144)\b/.test(output)) return is('stopped', 'it was cut off')
  if (fields.backgroundTaskId) return is('running', 'in the background')
  if (tool !== 'Bash') {
    if (!isError) return /(?:❌|✗) .*[Ff]ailed|^Build failed/m.test(output) && /build|test|run/i.test(tool || '') ? is('failed', 'the run failed') : is('fine')
    if (/is asleep\. (?:Wex|Lostty) is waking it/.test(output)) return is('fine', 'delivered when it wakes')
    if (/File does not exist|File not found|No such file|not found/i.test(output.slice(0, 300)) && /Read|Grep|Glob|get|read|list/i.test(tool || '')) return is('found-nothing', 'not there')
    // Claude reads the file again and retries: nothing for you to see to.
    if (/String to replace not found|has not been read|has been (?:modified|unexpectedly)/.test(output)) return is('fine', 'tried again')
    return is('failed', output.replace(/<\/?tool_use_error>/g, '').split('\n')[0]?.slice(0, 400) || 'the tool returned an error')
  }
  const k = kinds(command), text = trimmed(output), looked = k.p.some(([w]) => SEARCH.has(w) || /^(?:ls|cat|head|tail|stat)$/.test(w))
  const [last = '', lastAll = ''] = k.p[k.p.length - 1] ?? []
  if (!k.only) {
    const tables = [k.test && FAIL.test, (k.build || k.test) && FAIL.build, k.git && FAIL.git, k.script && FAIL.script].filter((t): t is RegExp => t instanceof RegExp)
    if (tables.length) {
      const f = failure(text, tables)
      if (f.bad) return is('failed', f.bad.slice(0, 400))
      if (f.cleared && !isError && !fields.hiddenRunFailure) return is('fine', 'failed, then passed')
    }
  }
  // Claude Code read the failure itself, in a command this doesn't know.
  if (fields.hiddenRunFailure) return is('failed', text.split('\n').find(l => /error|fail/i.test(l))?.trim().slice(0, 400))
  const broken = text.split('\n').find((l) => BROKEN.test(l))
  if (broken) return is('failed', broken.slice(0, 400))
  if (isError) {
    if (!k.only && SHELL_BROKE.test(text)) return is('failed', (text.match(SHELL_BROKE) || [''])[0])
    if (k.only && /^(?:parse error|syntax error|.*command not found|fatal: )/m.test(text)) return is('failed', 'the command is broken')
    if ((k.build || k.test) && NOT_THERE.test(text.split('\n').pop())) return is('failed', 'what it should have made is not there')
    if (!text || (NOT_THERE.test(text) && text.split('\n').length < 4)) return looked ? is('found-nothing', 'no match') : is('cant-tell', 'no output')
    // It ends with a failure of its own choosing: `|| exit 2`, `|| false`.
    if ((/^exit [1-9]/.test(lastAll) || /\|\| *false\W*$/.test(command)) && text) return is('failed', text.split('\n').pop()!.trim().slice(0, 400))
    if (k.only || SEARCH.has(last) || LOOK.has(last) || /git (?:merge-base|diff|rev-parse|status|log|branch)\b/.test(lastAll)) return is('fine', 'the last check said no')
    return is('cant-tell', 'nonzero exit, no reason given')
  }
  if (/^(?:fatal|usage|parse error)\b/i.test(text) && text.split('\n').length < 4) return is('failed', text.slice(0, 400))
  if (!text && (fields.returnCodeInterpretation === 'No matches found' || (k.only && SEARCH.has(k.p[0]?.[0] ?? '')))) return is('found-nothing', 'no match')
  return is('fine')
}

