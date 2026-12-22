// Keys never show on a line: a raw command or an error can hold one.
// `TurnMask.swift` hides the same shapes in the pin.

const WITHIN = /\b(?:sk-(?:ant-|proj-|svcacct-)?[\w-]{20,}|(?:sk|rk|pk|whsec)_(?:live_|test_)?[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_\w{30,}|AIza[\w-]{30,}|AQ\.[\w-]{30,}|ya29\.[\w-]{20,}|GOCSPX-[\w-]{20,}|xox[abprs]-[\w-]{10,}|(?:AKIA|ASIA)[A-Z0-9]{16}|sb(?:p|_secret|_publishable)_[\w-]{20,}|eyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]{5,}|(?:figd|glpat|npm|hf|r8|xai|gsk|pplx|phc|phx|tvly|dop_v1)[_-][\w-]{20,})|-----BEGIN [A-Z ]*PRIVATE KEY-----/g
// The value after a word that says it's one: it has a digit, as "the token is
// expired" hides nothing.
const AFTER = /((?:(?:api|access|private)[ _-]?key|secret|token|password|passcode|passwd|pwd|auth)(?:_(?:access_)?key)?\b["']?\s*(?:is|=|:)\s*["']?)(?=\S*\d)(?!\$)[^\s"'”]{8,}/gi
const HEADER = /\b(authorization: *\w+ |(?:bearer|basic) (?=\S*\d))(?!\$)[\w\-.~+/=]{12,}/gi
const LINK = /(\w+:\/\/[^/\s:@]+:)(?!\$)[^@\s/]{6,}(?=@)/g
// Anything else long and random.
const LONG = /(?<![\w/.=-])[\w+/-]{32,}={0,2}(?![\w/.-])/g

const isRandom = (s: string) =>
  /\d/.test(s) && /[A-Z]/.test(s) && /[a-z]/.test(s) && (s.match(/\//g) ?? []).length < 2 && !s.includes('--')
  && (s.match(/[a-z]{4,}/g) ?? []).length < 3 && !/^[0-9a-f-]+$/i.test(s)

export function masked(text: string): string {
  return text.replace(WITHIN, '••••').replace(LINK, '$1••••').replace(HEADER, '$1••••').replace(AFTER, '$1••••').replace(LONG, s => (isRandom(s) ? '••••' : s))
}
