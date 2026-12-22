import { expect, test } from 'claude-code/testing'

// The engine beneath the mod: a Wex pane (or a Lostty one, from before the
// rename), the view on unless `off` is there.
function pane(on: any, { off = false, surface = '1', name = 'WEX_SURFACE' } = {}) {
  on('env.get', (_: any, e: any) => ({ value: { [name]: surface, HOME: '/h' }[e.name as string] }))
  on('fs.exists', () => ({ value: off }))
  on('session.info', () => ({ value: { isScreenReader: false } }))
}
const bash = (id: string, output: unknown, more = {}) => ({
  plugin: 'lostty-turn-view', surface: 'terminal' as const, component: 'ToolUse' as const, requestId: id,
  props: { tool_use_id: id, tool: 'Bash', input: { command: 'make', description: 'Build the app' }, output, isRunning: false, isErrored: false, isInterrupted: false, isExpanded: false, ...more },
})
async function words($: any, node: any): Promise<string> {
  const ui = await $.ui.mount(node)
  const found = await ui.find({ type: 'Text', text: /\S/ })
  await ui.unmount()
  return found?.text ?? ''
}

test('a step is its own words, and a failure says so', async ($: any, on: any) => {
  pane(on)
  expect(await words($, bash('a', { stdout: 'ok', stderr: '' }))).toContain('Build the app')
  const ui = await $.ui.mount(bash('b', 'Exit code 2\nmake: *** [all] Error 1', { isErrored: true }))
  expect((await ui.find({ type: 'Text', text: /failed/ }))?.text).toContain('failed')
  await ui.unmount()
})

test('a pane from before the rename draws steps too', async ($: any, on: any) => {
  pane(on, { name: 'LOSTTY_SURFACE' })
  expect(await words($, bash('e', { stdout: 'ok', stderr: '' }))).toContain('Build the app')
})

test('outside Wex, switched off, or opened with ctrl+o, Claude Code draws', async ($: any, on: any) => {
  pane(on, { off: true })
  on('ui.render', ($: any, e: any) => $.ui.resolve(e).Text({ children: 'engine' }))
  expect(await words($, bash('c', { stdout: 'ok', stderr: '' }))).toBe('engine')
  expect(await words($, bash('d', { stdout: 'ok', stderr: '' }, { isExpanded: true }))).toBe('engine')
})

test('the what-i-know card shows whole under its row, its title and states drawn', async ($: any, on: any) => {
  pane(on)
  const printed = '● What this terminal knows  wt-7\n\n  AREA         WHAT I DID     STATE\n  Wex rename   Lostty to Wex  ✓ installed\n  Tests        fix found      ○ your call\n\n  Next: keep test windows hidden?'
  const ui = await $.ui.mount(bash('k', { stdout: printed, stderr: '' }, { input: { command: "wex +card <<'EOF'\n{}\nEOF", description: 'Show what this terminal knows, as a card' } }))
  expect((await ui.find({ type: 'Text', text: /Show what this terminal knows/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /What this terminal knows$/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /✓ installed/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /○ your call/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /keep test windows hidden/ }))?.text).toBeTruthy()
  await ui.unmount()
})

test('a queue card shows whole, its marks drawn', async ($: any, on: any) => {
  pane(on)
  const printed = '● Queue  wt-7\n\n  TASK          FROM  STATE\n  Drag zones    you   ▸ working\n  Page flash    you   ◦ next\n  Queue skill   you   ! build it?'
  const ui = await $.ui.mount(bash('q', { stdout: printed, stderr: '' }, { input: { command: "wex +card <<'EOF'\n{}\nEOF", description: 'Show the queue, as a card' } }))
  expect((await ui.find({ type: 'Text', text: /▸ working/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /◦ next/ }))?.text).toBeTruthy()
  expect((await ui.find({ type: 'Text', text: /! build it\?/ }))?.text).toBeTruthy()
  await ui.unmount()
})
