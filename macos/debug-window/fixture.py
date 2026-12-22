# fixture.py <home> <bundle-id>: a test home laid out like the wex artifact's sample data (index.html's script):
# zones, sub-zone, cards c1-c8, c1's two Gemini helpers, the split in c3, tickets, the manager, c4 asleep, jobs,
# task summaries, background tasks with the artifact's names, order, times and output, and fake agents.
#
# Every pane's shell sources home/.zshrc, which runs home/fake/<pane>.zsh: it prints the artifact's terminal text
# (ANSI colors, so wex's terminal palette applies, as with Claude's "Dark mode (ANSI colors only)" theme) and feeds
# Lostty the hook events a real agent would (lostty +claude-state / +claude-usage), then holds the pane with a
# sleep renamed `claude` (or `agy`). No command is typed into any pane.
#
# Times: the artifact's ages are reached at the shot time T = now + WEX_SHOT_DELAY seconds (default 750, about
# 12.5 minutes, as 'sharpen' has waited 12m). c2 asks its question at launch and c6 at T-270 s, so at T their chips
# read 'Waiting 12m' and 'Waiting 4m'. Background tasks come in a restart handoff with their start times set
# against T. home/plan.json keeps T for shoot-app.py. WEX_SHOT_DELAY=0 makes everything happen at once.
import hashlib, html, json, os, re, shutil, subprocess, sys, time, uuid
home, bid = sys.argv[1], sys.argv[2]
HERE = os.path.dirname(os.path.abspath(__file__))
NOW = time.time()
DELAY = int(os.environ.get('WEX_SHOT_DELAY', '750'))
T = NOW + DELAY
O = 50000
def U(): return str(uuid.uuid4()).upper()
def d(p):
    full = os.path.join(home, p); os.makedirs(full, exist_ok=True); return full
def write(p, text, mode='w'):
    full = os.path.join(home, p); os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, mode) as f: f.write(text)
    return full
def jdump(p, obj): return write(p, json.dumps(obj))
SUP = 'Library/Application Support/Lostty'
ORCA = SUP + '/editions/orca'
lt = 'projectrepos/lostty'
wt = f'{lt}/.claude/worktrees'

# ---- canvas: zones and cards (index.html:236-254) ----
zones = [
 dict(id=U(), name='wex', color='blue', x=0, y=0, w=1680, h=1600, folder='~/projectrepos/lostty', prefix='LT', brief="Mac terminal and iPhone companion on Ghostty's engine.", key='lostty'),
 dict(id=U(), name='Canvas', color='blue', parent='lostty', x=60, y=880, w=1560, h=660, folder='~/projectrepos/lostty', brief='Panning, zoom and card layout.', key='canvasz'),
 dict(id=U(), name='Birch', color='green', x=1900, y=80, w=860, h=1580, folder='~/projectrepos/birch', prefix='BI', brief='Recipe app with a widget.', key='birch'),
 dict(id=U(), name='Website', color='orange', x=300, y=1760, w=900, h=600, folder='~/projectrepos/lostty', prefix='WE', brief='The wex site and its Custom page.', key='web'),
]
byKey = {z['key']: z for z in zones}
# (card, x, y, w, h, panes): pane = (key, title, folder, job). c1's helpers are panes of its card (a stack).
cards = [
 ('c8', 1500, 1820, 560, 380, [('c8:0', 'zsh ~', '', None)]),
 ('c2', 880, 60, 740, 700, [('c2:0', 'sharpen', f'{wt}/wt-5', 'Feature')]),
 ('c3', 120, 940, 900, 560, [('c3:0', 'Gemini 3: self-check', f'{wt}/wt-7-7', 'Research'), ('c3:1', 'zsh · build', lt, None)]),
 ('c4', 1080, 940, 480, 560, [('c4:0', 'canvas pan perf', f'{wt}/wt-9', 'Performance')]),
 ('c5', 1960, 140, 740, 760, [('c5:0', 'recipe sync', 'projectrepos/birch/.claude/worktrees/sync-deletes', 'Bug fix')]),
 ('c6', 1960, 960, 740, 640, [('c6:0', 'push fix', 'projectrepos/birch/.claude/worktrees/widget-push', 'Bug fix')]),
 ('c7', 360, 1820, 780, 480, [('c7:0', 'custom page', 'projectrepos/lostty/website', None)]),
 # Last, so the window opens with it focused (the artifact's focused='c1').
 ('c1', 60, 60, 760, 760, [('c1:0', 'side menu', f'{wt}/wt-7', 'Feature'),
                          ('h1', 'Gemini 1: wex look in Lostty', f'{wt}/wt-7-5', 'Research'),
                          ('h2', 'Gemini 4: fresh check of answer 1', f'{wt}/wt-7-8', 'Review')]),
]
P = {}       # pane key -> UUID
names = {}   # UUID -> (card, title), for people reading the home
out_cards = []
for cid, x, y, w, h, ps in cards:
    views = []
    for key, title, rel, job in ps:
        pid = U(); P[key] = pid; names[pid] = (cid, title)
        # WEX_FREE_TITLE=<key>: that pane's title follows its terminal, as a real one does.
        fixed = key != os.environ.get('WEX_FREE_TITLE')
        views.append({'view': {'title': title, 'isUserSetTitle': fixed, 'pwd': d(rel) if rel else home, 'uuid': pid}})
    if len(views) == 1:
        tree = {'version': 1, 'root': views[0]}
    elif cid == 'c3':
        tree = {'version': 1, 'root': {'split': {'ratio': 0.5, 'direction': {'horizontal': {}}, 'left': views[0], 'right': views[1]}}}
    else:  # c1: the royal, then its helpers; zoomed to the royal, as a stack shows one terminal.
        helpers = {'split': {'ratio': 0.5, 'direction': {'horizontal': {}}, 'left': views[1], 'right': views[2]}}
        tree = {'version': 1, 'root': {'split': {'ratio': 0.5, 'direction': {'horizontal': {}}, 'left': views[0], 'right': helpers}},
                'zoomed': {'path': [{'left': {}}]}}
    out_cards.append({'frame': [[O + x, O + y], [w, h]], 'tree': tree, 'focused': views[0]['view']['uuid']})
out_zones = []
for z in zones:
    e = {'id': z['id'], 'name': z['name'], 'color': z['color'], 'folder': z['folder'], 'brief': z['brief'],
         'frame': [[O + z['x'], O + z['y']], [z['w'], z['h']]]}
    if z.get('parent'): e['parent'] = byKey[z['parent']]['id']
    if z.get('prefix'): e['keyPrefix'] = z['prefix']
    if z['key'] == 'lostty': e['manager'] = P['c1:0']  # 'side menu' is wex's manager (index.html:245)
    out_zones.append(e)
tickets = [('LT-41', 'lostty', 'Side menu', 'working', 'c1:0'), ('LT-39', 'lostty', 'Pasted prompts and Sharpen', 'review', 'c2:0'),
           ('LT-42', 'canvasz', 'wex look: self-check', 'working', 'c3:0'), ('LT-37', 'canvasz', 'Pan stutter at 30%', 'blocked', None),
           ('LT-43', 'lostty', 'Phone shows zones', 'queued', None), ('BI-12', 'birch', 'Sync deletes', 'working', 'c5:0'),
           ('BI-13', 'birch', 'Widget push', 'review', 'c6:0'), ('WE-5', 'web', 'Custom page copy', 'queued', None)]
out_tickets = [dict({'key': k, 'summary': t, 'state': st, 'zone': byKey[z]['id']}, **({'agentPane': P[p]} if p else {})) for k, z, t, st, p in tickets]
# The artifact's first view (index.html:271): view {x:-80, y:-80, z:.6} on a 1296x948 canvas, so the canvas's
# middle is world (1000, 710). The window is the artifact's 1566x948 body; the side menu takes 270 of it.
# WEX_VIEW=<card id> centres the first view on that card instead: a copy's window under other windows draws only the
# terminals in view at launch (CanvasController.updateVisibility), so cards c5-c8 are shot from such a copy.
center = [O + 1000, O + 710]
for cid, x, y, w, h, ps in cards:
    if cid == os.environ.get('WEX_VIEW'): center = [O + x + w / 2, O + y + h / 2]
saved = {'visible': True, 'zoom': 0.6, 'center': center, 'zones': out_zones, 'cards': out_cards,
         'board': {'panels': [], 'tickets': out_tickets}}
import base64
state = base64.b64encode(json.dumps({'saved': saved}).encode()).decode()
sess = {'at': NOW - 60, 'panes': list(P.values()), 'conversations': {},
        'windows': {'groups': [{'selected': 0, 'miniaturized': False, 'tabs': [], 'frame': [[60, 60], [1566, 948]],
                                'canvas': {'fullscreen': False, 'state': state}}]}}
jdump(f'{SUP}/last-session-{bid}.json', sess)
write('panes.json', json.dumps({k: P[k] for k in P}, indent=1))

# ---- Orca's own files: helpers, jobs, helper titles, summaries ----
jdump(f'{ORCA}/spawned.json', {P['h1']: P['c1:0'], P['h2']: P['c1:0']})
rows = {P[k]: {'job': job} for _, _, _, _, _, ps in cards for k, _, _, job in ps if job}
rows[P['h1']]['title'] = 'Gemini 1: wex look in Lostty'
rows[P['h2']]['title'] = 'Gemini 4: fresh check of answer 1'
jdump(f'{ORCA}/rows.json', rows)
# What was asked in each pane, and the pin's short line for it (TERM[...].turn, tabs: index.html:246, 412-427).
ASK = {
 'c1:0': ("the side menu rows don't match the design. start with the spacing, then the colors", 'match side menu rows to the design, spacing first'),
 'c2:0': ("pasted prompts get sharpened when they shouldn't. mock both ways and ask me", "pasted prompts sharpened when they shouldn't, mock both + ask"),
 'c3:0': ('Round 2. Re-check your own answer at gemini3.md against the code in Lostty', 're-check gemini3.md answer against Lostty code'),
 'c4:0': ('the canvas stutters when i pan zoomed out with lots of cards. find why', 'find why pan stutters zoomed out with many cards'),
 'c5:0': ("deleting a recipe on the phone doesn't remove it on the mac. fix it", 'fix phone recipe deletes not reaching Mac'),
 'c6:0': ("the widget doesn't update after a push. fix it and get it on my phone", 'fix widget not updating after push, install on phone'),
 'h1': ('Round 2. Another session answered the same questions on its own', "round 2: compare with the other session's answer"),
 'h2': ('Check another session\'s answer: the "wex" look in Lostty', "check other session's wex look answer"),
}
REF = 978307200  # JSONEncoder's default dates count from 2001
jdump(f'{ORCA}/task-summaries.json', {hashlib.sha256(a.encode()).digest()[:12].hex(): {'summary': s, 'at': NOW - REF} for a, s in ASK.values()})
# Lostty's hooks for Claude and Gemini in this home, as a set-up Mac has them: no "isn't connected" bubbles.
d('.gemini')
if os.environ.get('WEX_BIN'):
    for agent in ('claude', 'agy'):
        subprocess.run(['env', '-i', f'HOME={home}', 'PATH=/usr/bin:/bin', os.environ['WEX_BIN'], '+claude-hooks', 'install', f'--agent={agent}'], capture_output=True)
# cards-04: Claude's theme, "Dark mode (ANSI colors only)", in this home only.
d('.claude')
cs = os.path.join(home, '.claude/settings.json')
settings = json.load(open(cs)) if os.path.exists(cs) else {}
settings['theme'] = 'dark-ansi'
jdump('.claude/settings.json', settings)

# ---- c4 asleep (index.html:249): its Claude went to sleep, its request and reply kept ----
SESS = {k: str(uuid.uuid4()) for k in ASK}
jdump(f'{SUP}/handoff/sleeping.json', [{'pane': P['c4:0'], 'sessionId': SESS['c4:0'], 'name': 'wt-9', 'tmux': 'wt-9',
                                       'folder': os.path.join(home, wt, 'wt-9'), 'model': 'opus'}])
at = int((NOW - 900) * 1000)
write(f'{SUP}/turn-view/asks/{P["c4:0"]}.jsonl',
      json.dumps({'at': at, 'by': 'you', 'session': SESS['c4:0'], 'text': ASK['c4:0'][0]}) + '\n' +
      json.dumps({'at': at + 272000, 'by': 'agent', 'session': SESS['c4:0'], 'text': 'The minimap redraws on every scroll event. Throttling it next.'}) + '\n')

# ---- background tasks (index.html:607-615), handed on as by a restart, started against T ----
TR = {k: os.path.join(home, f'.claude/projects/x/{SESS[k]}.jsonl') for k in SESS}
for f in TR.values(): write(f, '')
def out(tid, lines, quiet=None):
    p = write(f'tasks/{tid}.output', '\n'.join(lines) + '\n')
    # Last output just before the shot, so only the quiet one reads 'maybe stuck' (quiet 5 min or more).
    q_ = 5 if quiet is None else quiet
    os.utime(p, (T - q_, T - q_))
    return p
def subagent(key, tid, caption, steps):
    p = TR[key][:-len('.jsonl')] + f'/subagents/agent-{tid}.jsonl'
    os.makedirs(os.path.dirname(p), exist_ok=True)
    lines = [{'type': 'user', 'parentUuid': None, 'message': {'role': 'user', 'content': caption}}]
    for s in steps:
        lines.append({'type': 'assistant', 'parentUuid': 'x', 'message': {'role': 'assistant', 'content': [s]}})
    with open(p, 'w') as f: f.write('\n'.join(json.dumps(l) for l in lines) + '\n')
    with open(p[:-len('.jsonl')] + '.meta.json', 'w') as f: json.dump({'agentType': 'Explore', 'description': caption}, f)
    return p
def tool(name, **inp): return {'type': 'tool_use', 'name': name, 'input': inp}
def text(t): return {'type': 'text', 'text': t}
def task(tid, kind, title, path, ago, status='running', took=None, **extra):
    t = dict(id=tid, kind=kind, title=title, status=status, started=T - ago, **extra)
    if path: t['path'] = path
    if took is not None: t['ended'] = T - ago + took
    return t
c1a = subagent('c1:0', 'a1', 'Find where zones load', [tool('Read', file_path='macos/Sources/CanvasModel.swift'),
      tool('Grep', pattern='ZoneStore', path='macos/Sources'), tool('Read', file_path='macos/Sources/ZoneStore.swift'),
      text('Zones load in ZoneStore.load(), called from CanvasController.init')])
c5e = subagent('c5:0', 'e1', 'Find every caller of deleteRecipe', [tool('Grep', pattern='deleteRecipe('),
      text('4 callers: RecipeSync, PhoneBridge, WidgetPush, Tests')])
wf = TR['c5:0'][:-len('.jsonl')] + '/workflows/wf_review'
os.makedirs(wf, exist_ok=True)
with open(wf + '/journal.jsonl', 'w') as f:
    for i, l in enumerate(['Opus 5.5: reading the diff', 'Sonnet 5.5: 2 notes on offline deletes', 'Haiku 5.5: tests look complete']):
        f.write(json.dumps({'agentId': f'r{i}', 'type': 'started', 'label': l}) + '\n')
os.utime(wf + '/journal.jsonl', (T - 20, T - 20))
# Oldest first: the strip shows failed, then maybe stuck, then the rest newest first.
tasks = {
 P['c1:0']: [task('b1', 'shell', 'make lint', out('b1', ['swiftlint lint --strict', 'SideMenu.swift:41: error: Line Length Violation: 182 > 160', 'error: SideMenu.swift:41: line too long (182 > 160)']), 70, 'failed', 7),
             task('a1', 'subagent', 'Explore', c1a, 42)],
 P['c2:0']: [task('c1', 'shell', 'swift build -c release', out('c1', ['Building for production...', '[412/980] Compiling LosttyKit PaneSharpens.swift'], quiet=390), 760)],
 P['c5:0']: [task('h1', 'timer', 'Check CI', None, 2400, due=T + 720, cron='*/15 * * * *', every='Every 15 minutes'),
             task('f1', 'watch', 'Watch the phone log', out('f1', ['[phone] sync: 2 changes sent', '[phone] sync: delete BI-12 acknowledged']), 1500),
             task('g1', 'team', 'Review team · 3 agents', wf, 300),
             # Done 0:38 after it started; a done row stays 5 s in the app, so shoot-app.py ends it just before its shots.
             task('e1', 'subagent', 'Explore', c5e, 38),
             task('d1', 'shell', 'swift test --filter RecipeSyncTests', out('d1', ["Test Case 'testAddSyncs' passed (0.31 s)", "Test Case 'testRenameSyncs' passed (0.28 s)", "Test Case 'testDeleteSyncs' passed (0.42 s)"]), 95)],
}
dead = subprocess.Popen(['/usr/bin/true']); dead.wait()
jdump(f'{SUP}/restart-{bid}.json', {'pid': dead.pid, 'at': NOW, 'claude': {}, 'stayAwakeOn': False, 'hookAgents': [], 'tasks': tasks})

# ---- the terminals' text (index.html:401-429, CAPS at :397) in ANSI colors ----
E = '\x1b['
PAL = {'#2C2832': 0, '#E8737E': 1, '#5FCB8A': 2, '#E0B55A': 3, '#6FA8FF': 4, '#D58AD0': 5, '#5CC6C9': 6, '#E8E2EE': 7,
       '#8C8496': 8, '#F29AA2': 9, '#8ADBA9': 10, '#ECCB85': 11, '#9DC3FF': 12, '#E3ADDF': 13, '#8AD8DA': 14, '#F1EEF5': 15}
def fg(n): return f'{E}{30 + n if n < 8 else 82 + n}m'
R, DIM, BOLD, G, Y, C, K = f'{E}0m', fg(8), f'{E}1m', fg(2), fg(3), fg(4), fg(5)
def caps_line(h):
    o = ''
    for part in re.split(r'(<span style="[^"]*">|</span>)', h):
        if part.startswith('<span'):
            codes = []
            for prop in part[13:-2].split(';'):
                k, _, v = prop.partition(':')
                if k == 'color': codes.append(fg(PAL[v])[2:-1] if v in PAL else f'38;2;{int(v[1:3],16)};{int(v[3:5],16)};{int(v[5:7],16)}')
                elif k == 'background': codes.append(f'48;2;{int(v[1:3],16)};{int(v[3:5],16)};{int(v[5:7],16)}')
                elif k == 'font-weight': codes.append('1')
                elif k == 'text-decoration': codes.append('4')
                elif k == 'opacity': codes.append('2')
            o += f'{E}{";".join(codes)}m'
        elif part == '</span>': o += R
        else: o += html.unescape(part)
    return o
CAPS = json.load(open(os.path.join(HERE, 'caps.json')))  # the artifact's CAPS, its terminals' captured screens
def cap(name, live):
    b = CAPS[name]['body']
    return [caps_line(l) for l in (b[:len(b) * 7 // 10] if live else b) + CAPS[name]['foot']]
S = lambda t: f'{DIM}    {t}{R}'
N = lambda t: f'  {t}'
A = lambda t: f'{BOLD}●{R} {t}'
END = lambda t: f'{DIM}  {t}{R}'
SH = lambda dir, br, cmd: f'{C}{dir}{R}' + (f' {DIM}{br}{R}' if br else '') + f' {BOLD}${R} {cmd}'
SPIN = f'{K}✻ Mustering…{R} {DIM}(41s · ↓ 2.3k tokens · esc to interrupt){R}'
MODE = f'{K}▸▸ bypass permissions on{R} {DIM}(shift+tab to cycle){R}'
TEXT = {
 'c1:0': ['', S('Search the commits about shells'), S('Read the turn view design'), S("Read the pin's drawing code"), S('Read how the mod draws each step'), '',
          N('The pin and the step lines live on the turn-view branch. Copying their look into the prototype.'), '', S('Read how the prototype writes its sample terminals'), S('Edit index.html'),
          S("Check the page's scripts")],
 'c2:0': ['', S('Read PaneSharpens.swift'), S('Mock both ways to handle a paste, to compare them'), S('Show the two options beside this terminal'), '', N('Two ways to handle pasted prompts. I mocked both.')],
 'c4:0': ['', S('Measure the pan at 30% zoom, with 40 cards'), S('Read MinimapView.swift'), S('Profile a pan, to see what redraws'), '',
          N('Pan stutters at 30% zoom with 40 cards: frame p95 24.1 ms, 61 dropped frames.'), '', S('Read CanvasScrollView.swift'), '',
          A('The minimap redraws on every scroll event. Throttling it next.'), '', END('4m 32s, replied 2:41 PM')],
 'c5:0': ['', S('Read RecipeSync.swift'), S('Edit RecipeSync.swift'), S('Run the sync tests, to see if deletes reach the Mac'), '', N('Deletes sync now, offline too. Running the widget tests.')],
 'c6:0': ['', S('Read WidgetPush.swift'), S('Edit WidgetPush.swift'), S('Build the release, to sign the widget fix'), '', N('The widget push fix is built and signed.')],
 'c7:0': [SH('~/website', 'custom', 'pnpm dev'), '', f'{G}  ▲ Next.js 16.1{R}', f'{DIM}  - Local:   http://localhost:3000{R}', '',
          f' {G}✓{R} Ready in 1.4s', f' {DIM}○ Compiling /custom …{R}', f' {G}✓{R} Compiled /custom in 812ms', f' {DIM}GET /custom 200 in 46ms{R}'],
 'c8:0': [SH('~', '', '')],
 'c3:0': cap('gemini3', True), 'c3:1': cap('shell', False), 'h1': cap('gemini1', False), 'h2': cap('gemini4', False),
}
QUESTION = {'c2:0': ('Pasted prompts: sharpen or skip?', ['Skip (Recommended)', 'Sharpen every paste', 'Ask each time']),
            'c6:0': ('Install on your iPhone now?', ['Yes, over the cable', 'Not now', 'Tell Claude what to do instead'])}
# What each agent's screen ends with: Claude's working line, prompt box and mode line (index.html:460-463); the
# waiting ones its question box instead of the prompt box (:461). Shells end with the cursor after their last line.
TAIL = {'c1:0': 'work', 'c5:0': 'work', 'c2:0': 'ask', 'c6:0': 'ask', 'c4:0': 'box'}
MODELS = {'c1:0': 'Opus 5.5', 'c2:0': 'Opus 5.5', 'c4:0': 'Opus 5.5', 'c5:0': 'Sonnet 5.5', 'c6:0': 'Opus 5.5'}
STEP = {'c1:0': "Check the page's scripts", 'c5:0': 'Run the sync tests, to see if deletes reach the Mac', 'c6:0': 'Build the release, to sign the widget fix'}
AGY = {'c3:0', 'h1', 'h2'}

def hook(key, state, payload, agent=None):
    return (state + (f' --agent={agent}' if agent else ''), json.dumps(payload))
def hooks(key):
    """The hook events a real agent in this pane would have sent, in order: (args, stdin JSON, at) with at a time
    to wait for (0 = now)."""
    if key not in ASK: return []
    pane_dir = os.path.join(home, dict((k, r) for _, _, _, _, _, ps in cards for k, _, r, _ in ps)[key])
    ask = ASK[key][0]
    if key in AGY:
        base = {'conversationId': SESS[key], 'transcriptPath': TR[key], 'cwd': pane_dir, 'modelName': 'gemini-4-neon-medium'}
        ev = [hook(key, 'start', dict(base, hookEventName='SessionStart'), 'agy'),
              hook(key, 'busy', dict(base, hookEventName='PreInvocation', invocationNum=0, lastUserInput=ask), 'agy')]
        if key != 'c3:0': ev.append(hook(key, 'idle', dict(base, hookEventName='Stop', fullyIdle=True), 'agy'))
        return [(a, p, 0) for a, p in ev]
    if key == 'c4:0': return []
    base = {'session_id': SESS[key], 'transcript_path': TR[key], 'cwd': pane_dir}
    ev = [(hook(key, 'start', dict(base, hook_event_name='SessionStart', source='startup', model='claude-opus-5-5')), 0),
          (hook(key, 'busy', dict(base, hook_event_name='UserPromptSubmit', prompt=ask)), 0)]
    if key in STEP:
        ev.append((hook(key, 'tool', dict(base, hook_event_name='PreToolUse', tool_name='Bash',
                                          tool_input={'command': 'true', 'description': STEP[key]})), 0))
    if key == 'c5:0':
        # 'Find every caller' ends when shoot-app.py touches fake/end-e1: a done row stays only 5 s in the app.
        ev.append((hook(key, 'resumed', dict(base, hook_event_name='SubagentStop', agent_id='e1', agent_type='Explore',
                                             agent_transcript_path=c5e)), 'end-e1'))
    if key == 'c1:0':
        ev.append((hook(key, 'subagent', dict(base, hook_event_name='SubagentStart', agent_id='a1', agent_type='Explore')), 0))
    if key in QUESTION:
        q, opts = QUESTION[key]
        ev.append((hook(key, 'tool', dict(base, hook_event_name='PreToolUse', tool_name='AskUserQuestion', tool_input={'questions': [
            {'question': q, 'header': 'Q', 'multiSelect': False, 'options': [{'label': o, 'description': o} for o in opts]}]})),
                   T - 270 if key == 'c6:0' and DELAY else 0))
    return [(a, p, t) for (a, p), t in ev]

def usage(key):
    return json.dumps({'session_id': SESS[key], 'model': {'id': 'claude-' + MODELS[key].lower().replace(' ', '-').replace('.', '-'), 'display_name': MODELS[key]},
                       'context_window': {'context_window_size': 200000, 'used_percentage': 35},
                       'rate_limits': {'five_hour': {'used_percentage': 29, 'resets_at': int(NOW) + 7200},
                                       'seven_day': {'used_percentage': 36, 'resets_at': int(NOW) + 400000}}})

d('fake/bin')
for trigger in ('end-e1',):  # a run's triggers start unset
    if os.path.exists(os.path.join(home, 'fake', trigger)): os.remove(os.path.join(home, 'fake', trigger))
for name in ('claude', 'agy', 'pnpm'):
    # A renamed copy of sleep, so the pane's process is named like the agent; re-signed, or macOS kills it.
    b = os.path.join(home, 'fake/bin', name)
    if not os.path.exists(b):
        shutil.copy('/bin/sleep', b); subprocess.run(['codesign', '--force', '-s', '-', b], capture_output=True)
def q(s): return "'" + s.replace("'", "'\\''") + "'"
for key, pid in P.items():
    lines = TEXT.get(key, [])
    tail = TAIL.get(key)
    write(f'fake/{pid}.txt', '\n'.join(lines))
    # Lostty starts shells with the owner's HOME; the fake's hooks must write into this home, never the owner's.
    sh = [f'export HOME={q(home)}', 'stty -echo', 'sleep 0.2' if key == 'c4:0' else 'sleep 1.5', "printf '\\e[H\\e[2J\\e[3J'", f'cat ~/fake/{pid}.txt',
          'cols=${COLUMNS:-80}; (( cols > 2 )) || cols=80; rule=${(l:$cols::─:)}']
    work = [f"printf '\\n%s\\n\\e[30m%s\\e[0m\\n\\e[35m›\\e[0m \\e7\\n\\e[30m%s\\e[0m\\n%s\\e8' {q(SPIN)} $rule $rule {q(MODE)}"]
    later_ask = tail == 'ask' and key == 'c6:0' and DELAY
    if tail == 'work':
        sh += work
    if later_ask:
        # c6 works until it asks at T-270, and the app reads a Claude pane without a working line as waiting. The box
        # must be on screen from launch (a copy under other windows stops drawing), so the working line is there too,
        # but concealed (SGR 8: tmux reads it, the card doesn't show it), and is erased when the question comes.
        spin_plain = q(re.sub(r'\x1b\[[0-9;]*m', '', SPIN))
        sh.insert(sh.index(f'cat ~/fake/{pid}.txt'), f"printf '\\e[8m%s\\e[0m' {spin_plain}")
    elif tail == 'box':
        sh += [f"printf '\\n\\e[30m%s\\e[0m\\n\\e[35m›\\e[0m \\e7\\n\\e[30m%s\\e[0m\\n%s\\e8' $rule $rule {q(MODE)}"]
    if tail == 'ask':
        box = []
        # index.html:143-144 .qbox: border rgba(224,162,58,.45) and a 5% amber fill over #121015, as 24-bit colors.
        EDGE, FILL = f'{E}38;2;111;82;38m', f'{E}48;2;28;23;23m'
        qq, opts = QUESTION[key]
        rows_ = [f'{BOLD}{qq}{R}', f'{Y}❯ 1. {opts[0]}{R}'] + [f'  {i + 2}. {o}' for i, o in enumerate(opts[1:])] + [f'{DIM}Enter to select · Esc to cancel{R}']
        plain = [re.sub(r'\x1b\[[0-9;]*m', '', r) for r in rows_]
        box += ["printf '\\e[?25l\\n'", 'w=$(( cols - 2 ))',
                f"printf '%s╭%s╮\\e[0m\\n' {q(EDGE)} ${{(l:$w::─:)}}"]
        for r, p in zip(rows_, plain):
            r = FILL + r.replace(R, R + FILL)
            box += [f"printf '%s│\\e[0m%s %s%*s\\e[0m%s│\\e[0m\\n' {q(EDGE)} {q(FILL)} {q(r)} $(( w - 1 - {len(p)} )) '' {q(EDGE)}"]
        box += [f"printf '%s╰%s╯\\e[0m\\n' {q(EDGE)} ${{(l:$w::─:)}}", f"printf '%s' {q(MODE)}"]
        sh += box
        if later_ask:
            sh += [f"( sleep $(( {int(T - 270)} - $(date +%s) )); printf '\\e7\\e[H\\e[2K\\e8' ) &!"]
    # The hooks: a real agent's events, in order; one that waits (c6's question) waits in the background.
    ev = hooks(key)
    for i, (args, payload, at_) in enumerate(ev):
        write(f'fake/{pid}.{i}.json', payload)
    now_ev = [(i, a) for i, (a, _, t) in enumerate(ev) if not t]
    later = [(i, a, t) for i, (a, _, t) in enumerate(ev) if t]
    hk = []
    if key in MODELS: hk.append(f'"$LOSTTY_BIN" +claude-usage < ~/fake/{pid}.usage.json')
    if key in MODELS: write(f'fake/{pid}.usage.json', usage(key))
    hk += [f'"$LOSTTY_BIN" +claude-state {a} < ~/fake/{pid}.{i}.json' for i, a in now_ev]
    for i, a, t in later:
        wait = f'while [ ! -e ~/fake/{t} ]; do sleep 0.2; done' if isinstance(t, str) else f'sleep $(( {int(t)} - $(date +%s) ))'
        hk.append(f'( {wait}; "$LOSTTY_BIN" +claude-state {a} < ~/fake/{pid}.{i}.json >/dev/null 2>&1 ) &!')
    hold = 'claude' if key in MODELS and key != 'c4:0' else 'agy' if key in AGY else 'pnpm' if key == 'c7:0' else None
    sh += ['{'] + hk + ['} >/dev/null 2>&1']
    # What the prompt would do first (lostty-tmux.zsh): name the tmux session after the folder (wt-7), tell the cwd.
    sh += ['(( $+functions[_lostty_precmd] )) && _lostty_precmd', 'sleep 0.5']
    sh += [f'exec ~/fake/bin/{hold} 10000000' if hold else 'exec /bin/sleep 10000000']
    write(f'fake/{pid}.zsh', '\n'.join(sh) + '\n')
# app.sh starts the app with ZDOTDIR set to this home, so every pane's zsh reads this .zshrc, not the owner's.
write('.zshrc', '# Each pane runs its fake (fixture.py): it prints the artifact\'s terminal and sends its agent\'s hook events.\n'
      f'[ -n "$LOSTTY_SURFACE" ] && [ -f {q(home)}/fake/$LOSTTY_SURFACE.zsh ] && source {q(home)}/fake/$LOSTTY_SURFACE.zsh\n')
jdump('plan.json', {'T': T, 'made': NOW, 'delay': DELAY, 'panes': P, 'sessions': SESS, 'transcripts': TR})
print('fixture ok', len(P), 'panes; shot time in', DELAY, 's')
