import type { Register } from 'claude-code'

// The turn view now ships inside lostty-sharpener (hooks/turn-view). Terminals
// opened while it was a mod of its own still load this folder: it does nothing,
// so they don't run the turn view twice.
export const register: Register = () => {}
