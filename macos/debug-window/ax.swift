// ax <pid> tree [depth] | press <title-or-label> | menu <Menu> <Item> | front
//   | focus <text>: focus the first terminal (AXTextArea) whose text holds <text>
//   | frame <label-prefix>: the first element whose label starts with it, as x y w h
//   | click <x> <y>: a click at that screen point, posted to the pid only (never the screen)
//   | raise: its largest window in front of other apps' windows, without making it the active app
// Talks only to the given pid's accessibility tree (never by app name).
import AppKit
import ApplicationServices
let a = CommandLine.arguments
guard a.count >= 3, let pid = pid_t(a[1]) else { print("usage"); exit(2) }
let app = AXUIElementCreateApplication(pid)
func attr(_ e: AXUIElement, _ n: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func label(_ e: AXUIElement) -> String {
  [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXIdentifierAttribute].compactMap { attr(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " | ")
}
func frame(_ e: AXUIElement) -> String {
  guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return "" }
  var pt = CGPoint.zero, sz = CGSize.zero
  AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
  return "(\(Int(pt.x)),\(Int(pt.y)) \(Int(sz.width))x\(Int(sz.height)))"
}
func walk(_ e: AXUIElement, _ d: Int, _ max: Int, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
  if visit(e, d) { return true }
  if d >= max { return false }
  for k in kids(e) { if walk(k, d + 1, max, visit) { return true } }
  return false
}
switch a[2] {
case "front":
  print(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
case "activate":
  NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateAllWindows]); usleep(300_000)
  print(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
case "raise":
  let wins = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
  let big = wins.max { w1, w2 in
    var s1 = CGSize.zero, s2 = CGSize.zero
    if let v = attr(w1, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s1) }
    if let v = attr(w2, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s2) }
    return s1.width * s1.height < s2.width * s2.height
  }
  if let big { print(AXUIElementPerformAction(big, kAXRaiseAction as CFString) == .success ? "raised" : "failed") } else { print("no window") }
case "tree":
  let max = a.count > 3 ? Int(a[3])! : 12
  _ = walk(app, 0, max) { e, d in
    let r = attr(e, kAXRoleAttribute) as? String ?? "?"
    if r != "AXMenuBar" { print(String(repeating: "  ", count: d) + r + " " + label(e) + " " + frame(e)) }
    return r == "AXMenuBar" ? false : false
  }
case "press":
  let t = a[3]; var done = false
  _ = walk(app, 0, 30) { e, _ in
    let r = attr(e, kAXRoleAttribute) as? String ?? ""
    if r == "AXMenuBar" { return false }
    if label(e).split(separator: "|").map({ $0.trimmingCharacters(in: .whitespaces) }).contains(t) {
      done = AXUIElementPerformAction(e, kAXPressAction as CFString) == .success; return done }
    return false }
  print(done ? "pressed" : "not found")
case "menu":
  guard let bar = attr(app, kAXMenuBarAttribute) else { print("no menubar"); exit(1) }
  let top = kids(bar as! AXUIElement).first { label($0) == a[3] }
  guard let top, let menu = kids(top).first else { print("no menu \(a[3])"); exit(1) }
  let item = kids(menu).first { label($0).hasPrefix(a[4]) }
  guard let item else { print("no item"); exit(1) }
  print(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? "pressed" : "failed")
case "focus":
  var done = false
  _ = walk(app, 0, 40) { e, _ in
    guard attr(e, kAXRoleAttribute) as? String == "AXTextArea", (attr(e, kAXValueAttribute) as? String)?.contains(a[3]) == true else { return false }
    done = AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success; return true }
  print(done ? "focused" : "not found")
case "frame":
  var out = "not found"
  _ = walk(app, 0, 40) { e, _ in
    guard label(e).hasPrefix(a[3]) else { return false }
    out = frame(e).trimmingCharacters(in: CharacterSet(charactersIn: "()")).replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "x", with: " "); return true }
  print(out)
case "click":
  let p = CGPoint(x: Double(a[3])!, y: Double(a[4])!)
  for t in [CGEventType.leftMouseDown, .leftMouseUp] {
    let ev = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
    ev.postToPid(pid); usleep(60_000)
  }
  print("clicked")
default: print("?")
}
