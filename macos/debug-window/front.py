# front.py <pid> : the frontmost app, and the test copy's window's place among on-screen windows
import sys, Quartz
from AppKit import NSWorkspace
pid=int(sys.argv[1])
front=NSWorkspace.sharedWorkspace().frontmostApplication()
print('front app:', front.localizedName(), front.processIdentifier(), '(test copy)' if front.processIdentifier()==pid else '')
ws=Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, Quartz.kCGNullWindowID)
ws=[w for w in ws if w.get('kCGWindowLayer')==0]
mine=[i for i,w in enumerate(ws) if w.get('kCGWindowOwnerPID')==pid]
others=[i for i,w in enumerate(ws) if w.get('kCGWindowOwnerPID')!=pid]
print('test window order:', mine[:3], 'first other app window:', others[:1], '→', 'BEHIND' if mine and others and mine[0]>others[0] else 'IN FRONT' if mine else 'not on screen')
