import { expect, test } from 'claude-code/testing'
import { card, heed, judged, mood, tone, line, lines, past, took, type Call } from './steps.ts'
import { masked } from './mask.ts'
import { verdict } from './verdict.ts'

const call = (tool: string, input: unknown, more: Partial<Call> = {}): Call =>
  ({ id: Math.random().toString(), tool, input, output: '', isRunning: false, isErrored: false, isInterrupted: false, ...more })
const bash = (command: string, stdout = '', description?: string, more: Partial<Call> = {}) =>
  call('Bash', { command, description }, { output: { stdout, stderr: '' }, ...more })

test('a step shows its description, and nothing when it went fine', () => {
  const listed = line(bash('ls -la', 'a\nb', 'List the files'))
  expect([listed.label, listed.heed, listed.state]).toEqual(['List the files', undefined, undefined])
})

test('a command with no description shows itself', () => {
  expect(line(bash('git status --short'))).toMatchObject({ label: 'git status --short', isRaw: true })
})

test('a failed build behind a pipe is failed, quietly once and with its reason the second time', () => {
  const out = 'CompileSwift A.swift\n/r/Bar.swift:5:1: error: cannot find \'edge\' in scope\n** BUILD FAILED **'
  const build = bash('xcodebuild build 2>&1 | tail -20', out, 'Build the app, to see the edge')
  const built = line(build)
  expect([built.label, built.heed, built.state, built.isLoud]).toEqual(['Build the app', undefined, 'failed', undefined])
  // Twice in a row is worth red; a pass between starts over.
  const again = line(bash('xcodebuild build | tail', out, 'Build it again'), [build, bash('ls', '', 'List')].map(past))
  expect(again).toMatchObject({ state: 'failed', isLoud: true, why: "Bar.swift:5:1: error: cannot find 'edge' in scope" })
  expect(line(build, [build, bash('xcodebuild build', '** BUILD SUCCEEDED **', 'Build it')].map(past)).isLoud).toBe(undefined)
})

test('a search that finds nothing, and a log that mentions failures, stay quiet', () => {
  expect(line(bash('grep -rn nothere .', '', 'Look for it', { isErrored: true, output: 'Error: Exit code 1' })).state).toBe(undefined)
  expect(line(bash('cat build.log', '** BUILD FAILED **', 'Read the log')).state).toBe(undefined)
})

test('a run that failed and then passed is fine; another runner does not clear it', () => {
  expect(verdict({ tool: 'Bash', command: 'swift test; swift test', output: 'Test run with 3 tests failed after 1s\nTest run with 3 tests passed after 1s' }).state).toBe('fine')
  expect(verdict({ tool: 'Bash', command: 'python3 -m unittest', output: 'FAILED (failures=1)\nOKAY then' }).state).toBe('failed')
})

test('a refusal, a stop and a file Claude reads again are not failures', () => {
  const no = "The user doesn't want to proceed with this tool use. The tool use was rejected"
  expect(line(bash('rm a', '', 'Remove it', { isErrored: true, output: no })).state).toBe('refused')
  expect(line(bash('sleep 9', '', 'Wait', { isInterrupted: true })).state).toBe('stopped')
  expect(line(call('Edit', { file_path: '/r/a.ts' }, { isErrored: true, output: '<tool_use_error>String to replace not found in file.</tool_use_error>' })).state).toBe(undefined)
})

test('a step sent to the background says started, as its row cannot change later', () => {
  expect(line(bash('make', '', 'Build', { output: { stdout: '', stderr: '', backgroundTaskId: 'b1' } })).state).toBe('started')
  expect(line(call('Agent', { description: 'Read the docs' }, { output: { status: 'async_launched' } }))).toMatchObject({ label: 'Agent: Read the docs', state: 'started' })
})

test('what reaches past the code is named, wherever it sits in the command', () => {
  const of = (command: string) => heed('Bash', { command })
  expect(of('git commit -m "hi" && rm -rf src/important')).toBe('deletes src/important')
  expect(of('rm foo.swift')).toBe('deletes foo.swift')
  expect(of('rm "$HOME/Library/Application Support/x" b/c')).toBe('deletes ~/Library/Application Support/x and 1 more')
  expect(of('D=$HOME/work; rm -rf $D/old')).toBe('deletes ~/work/old')
  expect(of('git push')).toBe('pushes')
  expect(of('git push --force origin main')).toBe('force-pushes')
  expect(of('git push origin --delete old')).toBe('deletes')
  expect(of('grep KEY .env')).toBe('reads a key')
  expect(of('xcrun devicectl device install app --device X a.ipa')).toBe('your phone')
  expect(of('open -n /tmp/A.app')).toBe('opens a window')
  expect(of('brew install jq')).toBe('installs')
  expect(of('bash macos/install.sh --edition orca')).toBe('installs')
  expect(of('rm -rf /tmp/../../etc/x')).toBe('deletes /tmp/../../etc/x')
  expect(of('git push origin HEAD:main 2>&1')).toBe('pushes')
  expect(heed('Read', { file_path: '/r/.env' })).toBe('reads a key')
})

test('what it runs through another program counts too', () => {
  const of = (command: string) => heed('Bash', { command })
  expect(of('ls | xargs rm')).toBe('deletes')
  expect(of('git checkout -- .')).toBe('deletes: git checkout -- .')
  expect(of('/r/macos/hb-slot sim x -- ship-ios.sh')).toBe('your phone')
  expect(of("zsh -c 'brew install jq'")).toBe('installs')
  expect(of('ship-ios.sh --help')).toBe(undefined)
  expect(of('git checkout main')).toBe(undefined)
  expect(of('tmux -L lostty kill-server')).toBe('stops a terminal')
  expect(of('tmux -L tv kill-server; kill -0 $P')).toBe(undefined)
  expect(of('TMUX_TMPDIR=/tmp/x tmux kill-server')).toBe(undefined)
  expect(of('killall Lostty')).toBe('stops Lostty')
  expect(of('pkill -f "wrangler dev --port 8799"')).toBe(undefined)
  expect(of(`osascript -e 'tell application "/r/build/Debug/Lostty.app" to quit'`)).toBe(undefined)
  expect(of(`osascript -e 'tell application "Notes" to quit'`)).toBe('stops Notes')
  expect(of('ssh box "rm -rf x"')).toBe('another computer')
  expect(of('zsh macos/install.sh')).toBe('installs')
  expect(of('curl -X DELETE https://x.dev/a')).toBe('deletes')
})

test('a variable means what it last said when a delete uses it', () => {
  const of = (command: string) => heed('Bash', { command })
  expect(of('D=/tmp/a; rm -rf $D; D=~/Projects/real; rm -rf $D')).toBe('deletes ~/Projects/real')
  expect(of('D=~/Projects; E="$D/my app"; rm -rf "$E"')).toBe('deletes ~/Projects/my app')
  expect(of('export D=~/Projects/real && rm -rf "$D"')).toBe('deletes ~/Projects/real')
  expect(of('D=$(mktemp -d); rm -rf "$D"')).toBe(undefined)
})

test('a command that ends with a failure it chose is failed', () => {
  const failed = (command: string, printed: string) =>
    judged({ id: 'a', tool: 'Bash', input: { command }, output: `Error: Exit code 2\n${printed}`, isErrored: true, isInterrupted: false, isRunning: false } as any).state
  expect(failed('echo broke >&2; exit 2', 'broke')).toBe('failed')
  expect(failed('[ -d out ] || { echo "no build"; exit 1; }', 'no build')).toBe('failed')
  expect(failed('do_work || false', 'no room')).toBe('failed')
  expect(failed('ls a; false', 'a')).toBe('fine')
})

test('a failed deploy or phone install is failed, whatever its exit said', () => {
  expect(line(bash('flyctl deploy | tail -5', 'Error: failed to fetch an image', 'Put it online'))).toMatchObject({ heed: 'publishes', state: 'failed' })
  expect(line(bash('xcrun devicectl device install app a.ipa | tail', 'ERROR: The application failed to install.', 'Put it on the phone'))).toMatchObject({ heed: 'your phone', state: 'failed' })
})

test('talking about a delete, or clearing a trial file, is not one; nor is a branch push', () => {
  const of = (command: string) => heed('Bash', { command })
  expect(of('cd /private/tmp/x && rm -rf frames pp.html')).toBe(undefined)
  expect(of('S=/private/tmp/x; rm $S/p19.png $T/a')).toBe(undefined)
  expect(of('git push -u origin my-branch')).toBe(undefined)
  expect(of('echo "rm -rf /"')).toBe(undefined)
  expect(of("cat <<'EOF'\nrm -rf src\nEOF")).toBe(undefined)
  expect(of('rm -rf /tmp/x/build 2>/dev/null')).toBe(undefined)
  expect(of('open -g a.html')).toBe(undefined)
  expect(of('cat .env.example')).toBe(undefined)
})

test('plain reads in a row share a line', () => {
  const read = (f: string) => call('Read', { file_path: `/r/${f}` })
  expect(lines([read('a.ts'), read('b.ts'), bash('ls', '', 'List'), read('c.ts')]).map(l => l.label)).toEqual(['Read a.ts, b.ts', 'List', 'Read c.ts'])
})

test('a branch push is said quietly, a bare one loudly', () => {
  expect(line(bash('git push -u origin my-branch', '', 'Push it'))).toMatchObject({ heed: undefined, aside: 'pushes my-branch' })
  expect(line(bash('git push', '', 'Push it'))).toMatchObject({ heed: 'pushes', aside: undefined })
})

test('a raw command drops the folder it opens with', () => {
  expect(line(bash('cd /Users/me/projects/app && S=/private/tmp/x; grep -n foo /Users/me/projects/app/src/Bar.swift')).label).toBe('grep -n foo …/Bar.swift')
  expect(line(bash('curl http://localhost:8787/status')).label).toBe('curl http://localhost:8787/status')
})

test('a crash says its last line', () => {
  const out = 'Traceback (most recent call last):\n  File "a.py", line 1\nValueError: bad row'
  expect(line(bash('python3 a.py', out, 'Run it'), [past(bash('python3 a.py', out, 'Run it'))]).why).toBe('ValueError: bad row')
  // Another script's failure isn't this one's second.
  expect(line(bash('python3 a.py', out, 'Run it'), [past(bash('python3 b.py', out, 'Run it'))]).isLoud).toBe(undefined)
})

test('many reads name the first few', () => {
  const reads = ['a', 'b', 'c', 'd', 'e', 'f'].map(f => call('Read', { file_path: `/r/${f}.ts` }))
  expect(lines(reads).map(l => l.label)).toEqual(['Read a.ts, b.ts, c.ts, d.ts and 2 more'])
})

test('a key never shows', () => {
  const key = 'sk-ant-' + 'a1B2'.repeat(8)
  expect(line(bash(`ANTHROPIC_API_KEY=${key} curl x`)).label).toBe('ANTHROPIC_API_KEY=•••• curl x')
  expect(masked('password: hunter2x9 then go')).toBe('password: •••• then go')
  expect(masked('postgres://me:s3cretpw9@db')).toBe('postgres://me:••••@db')
  expect(masked('curl -H "Authorization: Bearer abcDEF123456"')).toBe('curl -H "Authorization: Bearer ••••"')
  expect(masked('authorization: Basic ZGVtbzpwYXNzd29yZA==')).toBe('authorization: Basic ••••')
  for (const plain of ['the password is forgotten', 'the token is expired_now', 'Basic layout, two columns']) expect(masked(plain)).toBe(plain)
  expect(masked('DB_PASSWORD=hunter2x9 AWS_SECRET_ACCESS_KEY=abcd1234efgh')).toBe('DB_PASSWORD=•••• AWS_SECRET_ACCESS_KEY=••••')
  expect(masked('kZ3'.repeat(14))).toBe('••••')
  for (const plain of ['git show 3c5c2095c1b2a3948576a1b2c3d4e5f60718293a', 'the token is missing', 'macos/Sources/Features/Claude/PaneTurns.swift', 'echo "$TOKEN" password=$PW'])
    expect(masked(plain)).toBe(plain)
})

test('a search for a key hides it too', () => {
  expect(line(call('Grep', { pattern: 'password=hunter2x9' })).label).toBe('Search for “password=••••”')
  expect(line(bash('x', '', 'Try token=abcd1234efgh')).label).toBe('Try token=••••')
})

test('-h names a host unless it ends the command', () => {
  const of = (command: string) => heed('Bash', { command })
  expect(of('psql -h db.example.com -c "DROP TABLE users"')).toBe('deletes')
  expect(of('git push -h')).toBe(undefined)
  expect(of('npm publish --dry-run 2>&1 | tail')).toBe(undefined)
})

test('a step carries its time, and reads that share a line add theirs up', () => {
  expect(line(bash('ls', '', 'List the files', { ms: 420 })).ms).toBe(420)
  const [reads] = lines([call('Read', { file_path: '/a/one.ts' }, { ms: 200 }), call('Read', { file_path: '/a/two.ts' }, { ms: 300 })])
  expect(reads!.ms).toBe(500)
  expect([took(420), took(12_000), took(272_000)]).toEqual(['0.4s', '12s', '4m 32s'])
})


test('a command still being written waits for its words, and shows itself only when none come', () => {
  expect(line(bash('ls -la', '', undefined, { output: undefined, isPending: true }))).toEqual({ label: '', isPending: true })
  expect(line(bash('ls -la', '', 'List the files', { output: undefined, isPending: true })).label).toBe('List the files')
  expect(line(bash('ls -la', 'a')).label).toBe('ls -la')
})

test('a tag gets a color by what it does', () => {
  expect(heed('Agent', { description: 'Review it' })).toBe('starts an agent')
  expect(heed('Workflow', {})).toBe('starts agents')
  expect(heed('Artifact', { action: 'publish' })).toBe('publishes a page')
  expect(heed('mcp__claude-artifacts__publish_version', {})).toBe('publishes a page')
  expect(heed('Bash', { command: 'lostty +open-terminal "$PWD" --title Review' })).toBe('starts an agent')
  expect(heed('Bash', { command: 'lostty +visual page.html' })).toBe('opens a window')
  expect(['opens a window', 'starts an agent', 'publishes a page', 'installs', 'deletes', 'opens a window, deletes'].map(tone))
    .toEqual(['window', 'agent', 'made', 'made', 'risky', 'risky'])
})

test('a step\'s ending gets a color by how it ended', () => {
  expect(['failed', 'exit 3', 'refused', 'stopped', 'started', 'running', 'found nothing'].map(mood))
    .toEqual(['broke', 'broke', 'refused', 'cut', 'live', 'live', undefined])
})

test('a call the permission rules denied reads refused, not failed', () => {
  const denied = (output: string): Call => ({ id: '1', tool: 'Bash', input: { command: 'curl -s example.com' }, output, isRunning: false, isErrored: true, isInterrupted: false })
  const m = 'Permission to use Bash with command curl -s example.com has been denied.'
  expect([`Error: ${m}`, `<tool_use_error>${m}</tool_use_error>`].map(o => line(denied(o)).state)).toEqual(['refused', 'refused'])
})

test('the what-i-know card shows whole; any other command keeps one line', () => {
  const printed = '● What this terminal knows  wt-7\n\n  AREA  WHAT I DID  STATE\n  Rename  Lostty to Wex  ✓ installed\n'
  const run = (command: string, stdout: string): Call => ({ id: 'c', tool: 'Bash', input: { command }, output: { stdout, stderr: '' } })
  expect(card(run("wex +card <<'EOF'\n{}\nEOF", printed))).toBe(printed.trimEnd())
  expect(card(run('python3 other.py', printed))).toBeUndefined()
  expect(card(run('wex +card', 'error: the card needs a title'))).toBeUndefined()
})

test('a card from wex +card shows whole, however wex is called', () => {
  const printed = '● Queue  wt-7\n\n  TASK        FROM  STATE\n  Drag zones  you   ▸ working\n'
  const run = (command: string): Call => ({ id: 'q', tool: 'Bash', input: { command }, output: { stdout: printed, stderr: '' } })
  for (const command of ["wex +card <<'EOF'\n{}\nEOF", '"$WEX_BIN" +card < q.json', '${WEX_BIN} +card < q.json'])
    expect(card(run(command))).toBe(printed.trimEnd())
  expect(card(run('wex +cards'))).toBeUndefined()
  expect(card(run('wex +visual q.html'))).toBeUndefined()
})
