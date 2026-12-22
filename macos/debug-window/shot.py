# shot.py <pid> <out.png> [title] : capture the pid's largest window, or the one with this title (covered or not)
import sys, subprocess, Quartz
pid=int(sys.argv[1]); out=sys.argv[2]; title=sys.argv[3] if len(sys.argv)>3 else None
ws=Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionAll, Quartz.kCGNullWindowID)
best=None
for w in ws:
    if w.get('kCGWindowOwnerPID')!=pid or w.get('kCGWindowLayer')!=0: continue
    if title and w.get('kCGWindowName')!=title: continue
    b=w['kCGWindowBounds']; a=b['Width']*b['Height']
    if best is None or a>best[0]: best=(a,w['kCGWindowNumber'],b)
if not best: print("no window"); sys.exit(1)
subprocess.run(['screencapture','-x','-o','-l',str(best[1]),out]); print(best[1], dict(best[2]))
