import { expect, test } from 'claude-code/testing'

const ROW = {
  plugin: 'lostty-sharpener',
  component: 'AgentRow',
  requestId: 'a1',
  surface: 'terminal',
  props: { id: 'a1', rowIds: ['a1'], status: 'running', hasRow: true },
} as const

// Stands for the engine: records whether the row it was asked to draw is hidden.
function engine(on: any, env: Record<string, string>) {
  const hidden: boolean[] = []
  on('env.get', (_: unknown, e: { name: string }) => ({ value: env[e.name] }))
  on('ui.render', ($: any, e: any) => {
    hidden.push(e.props.isHidden === true)
    return $.ui.resolve(e).Text({ children: 'row' })
  })
  return hidden
}

test('in a Lostty pane, Claude Code hides its own row for each subagent', async ($: any, on: any) => {
  const hidden = engine(on, { LOSTTY_SURFACE: 'pane-1' })
  await (await $.ui.mount(ROW)).unmount()
  expect(hidden).toEqual([true])
})

test('a Wex pane hides them too', async ($: any, on: any) => {
  const hidden = engine(on, { WEX_SURFACE: 'pane-1' })
  await (await $.ui.mount(ROW)).unmount()
  expect(hidden).toEqual([true])
})

test('outside Lostty, the rows stay', async ($: any, on: any) => {
  const hidden = engine(on, {})
  await (await $.ui.mount(ROW)).unmount()
  expect(hidden).toEqual([false])
})
