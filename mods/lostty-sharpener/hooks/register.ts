import type { Register } from 'claude-code'
import { register as agentRows } from './agent-rows.ts'
import { register as sharpener } from './sharpener.ts'
import { register as turnView } from './turn-view/register.ts'

// Wex's mods, one folder for Claude Code to load: the prompt sharpener and
// the turn view. One folder, because a pane keeps the list of folders it was
// opened with: a part added here reaches terminals opened before it, live.
export const register: Register = (on, options) => {
  agentRows(on, options)
  sharpener(on, options)
  turnView(on, options)
}
