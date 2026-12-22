import type { Register } from 'claude-code'

// In a Wex pane each subagent already has a task row above the bar, so
// Claude Code's own list of them under the prompt goes. Elsewhere it stays.
export const register: Register = on => {
  on('ui.render', { component: 'AgentRow' }, async ($, e, next) => {
    const inLostty = (await $.env.get('WEX_SURFACE')) || (await $.env.get('LOSTTY_SURFACE'))
    return next(inLostty ? { ...e, props: { ...e.props, isHidden: true } } : e)
  })
}
