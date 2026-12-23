#if os(macOS)
import AppKit
import Combine
import CryptoKit
import Darwin
import SwiftUI
import WebKit

/// A UI design page's notes: boxes the owner drags over parts of the design, each with what to keep or
/// change. Kept beside the page as `<name>.notes.json`, drawn on the page, and sent with Reshoot.
@MainActor
final class WexDesignNotes: ObservableObject {
    struct Note: Codable, Identifiable, Equatable {
        var id = UUID()
        /// The box, in the page's own pixels from its top left.
        var x, y, w, h: Double
        /// The design's frame when the box was drawn: left, top and width, in the page's pixels. The box follows
        /// the frame when the page moves or scales it. Nil: drawn before this, or outside a design.
        var at: [Double]?
        var text: String
        /// Keep this part as it is; else change it.
        var keep: Bool
        /// The words under the box when it was drawn. The box shows only while they're under it again,
        /// so it hides when the design switches to another tab, state or alternative. Nil: always shown.
        var seen: String?
        /// Which screen the box was drawn on: the frame's title and the tabs, states and choices selected
        /// on the way down ("Gemini r1 › Appearance"). The box shows only there. Nil: drawn before this.
        var place: String?
        /// Short CSS path of the picked element.
        var path: String?
        /// Short outerHTML snippet of the picked element.
        var snippet: String?
        /// The draft (the page's alternative) the note applies to, by id, and its name then. The box shows
        /// only while that draft is showing. Nil: drawn before drafts, or on a page without them.
        var draft: String?
        var draftName: String?
        /// The draft it was drawn on, when it was warped to another one: its words then say where from.
        var from: String?

        var valid: Bool {
            [x, y, w, h].allSatisfy { $0.isFinite && Int(exactly: $0.rounded(.towardZero)) != nil }
        }
    }

    struct Rect: Codable, Equatable {
        var x, y, w, h: Double
    }

    /// One of the page's drafts, as its `__wexDraftList()` lists them.
    struct Draft: Codable, Equatable, Identifiable {
        var id: String
        var label: String
        var current: Bool
        /// The state on screen is marked "looks good" in this draft: the page keeps showing it as it was.
        var good: Bool?
    }

    /// Drafts made on the page, kept as `<name>.drafts.json`: copies (`of` the draft they copy), new names, and
    /// the draft the page opens on (Set default).
    struct MadeDrafts: Codable, Equatable {
        struct Copy: Codable, Equatable {
            var id: String
            var label: String
            var of: String
        }
        var copies: [Copy] = []
        var names: [String: String] = [:]
        var defaultDraft: String?
        /// States marked "looks good to me", by draft: the id of the copy of the design each one keeps showing.
        var good: [String: [String: String]]?

        var isEmpty: Bool { copies.isEmpty && names.isEmpty && defaultDraft == nil && (good ?? [:]).isEmpty }

        /// ` The owner marked …: leave them alone.`, or nothing.
        var goodLine: String {
            let marked = (good ?? [:]).sorted { $0.key < $1.key }.compactMap { draft, states -> String? in
                let ids = states.keys.filter(WexDesignNotes.isPlain).sorted()
                return ids.isEmpty || !WexDesignNotes.isPlain(draft) ? nil : "\(ids.joined(separator: ", ")) in draft \(draft)"
            }
            return marked.isEmpty ? "" : " The owner marked these states as looking good: " + marked.joined(separator: "; ")
                + ". The page keeps showing them as they were, so leave them alone."
        }

        /// Read from the page: bounded, and only well-formed short entries.
        static func parse(_ data: Data) -> MadeDrafts? {
            guard data.count <= 64 * 1024, var made = try? JSONDecoder().decode(MadeDrafts.self, from: data) else { return nil }
            let fine: (String) -> Bool = { !$0.isEmpty && $0.count <= 80 }
            made.copies = Array(made.copies.filter { fine($0.id) && fine($0.label) && fine($0.of) }.prefix(50))
            made.names = made.names.filter { fine($0.key) && fine($0.value) }
            if let id = made.defaultDraft, !fine(id) { made.defaultDraft = nil }
            made.good = made.good?.filter { fine($0.key) }.mapValues { $0.filter { fine($0.key) && GoodDoc.isID($0.value) } }
                .filter { !$0.value.isEmpty }
            return made
        }
    }

    /// One approval. Wex has no users yet, so it doesn't say whose.
    struct Approval: Codable, Equatable {
        var at: Date
    }

    /// A copy of a design as it was when a state in it was marked "looks good", kept as `<page>.good/<id>.html`.
    struct GoodDoc: Decodable {
        static let limit = 16 * 1024 * 1024
        /// What a page's copies may take together, so a page can't fill the disk with them.
        static let folderLimit = 64 * 1024 * 1024, countLimit = 200
        var id: String
        var html: String

        static func isID(_ id: String) -> Bool { id.range(of: #"\A[a-f0-9]{17,32}\z"#, options: .regularExpression) != nil }

        static func file(_ id: String, for page: URL) -> URL {
            page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".good")
                .appendingPathComponent(id + ".html")
        }
    }

    struct Pick: Equatable {
        var noteID: UUID
        var viewBox: Rect
        var pageBox: Rect
        var viewportBox: Rect
        var zoom: Double
        var scrollX: Double
        var scrollY: Double
        var tag: String
        var classes: [String]
        var path: String
        var snippet: String
        var elementRect: Rect?
        var elementViewRect: NSRect?
        var seen: String
        var place: String?
    }

    struct ImageComparison: Equatable {
        var same: Bool
        var diff: Double
        var sizeDiff: Double
    }

    struct FindResult: Decodable, Equatable {
        var innerWidth: Double
        var rect: [Double]
        var matchedBy: String
    }

    private struct TraceLine<In: Encodable, Out: Encodable>: Encodable {
        var at: String
        var note: String?
        var step: String
        var who: String
        var input: In
        var output: Out

        enum CodingKeys: String, CodingKey {
            case at, note, step, who
            case input = "in"
            case output = "out"
        }
    }

    private struct DrawIn: Encodable {
        var viewBox: Rect
        var zoom: Double
        var scrollX: Double
        var scrollY: Double
    }

    private struct DrawOut: Encodable {
        var pageBox: Rect
    }

    private struct ReadIn: Encodable {
        var viewportBox: Rect
    }

    private struct ReadOut: Encodable {
        var tag: String
        var classes: [String]
        var path: String
        var snippet: String
        var rect: Rect?
        var seen: String
        var place: String?
        var crop: String?
    }

    private struct SaveIn: Encodable {
        var keep: Bool
        var text: String
    }

    private struct SaveOut: Encodable {
        var file: String
        var count: Int
    }

    private struct SendIn: Encodable {
        var file: String?
        var count: Int
        var pageHash: String?
    }

    private struct SendOut: Encodable {
        var terminal: String
        var message: String
    }

    private struct VerifyIn: Encodable {
        var batch: String
        var expected: String
        var matchedBy: String?
    }

    private struct VerifyOut: Encodable {
        var same: Bool
        var diff: Double?
        var sizeDiff: Double?
        var crop: String?
    }

    private struct ReceiptIn: Encodable {
        var batch: String
    }

    static let traceLimit = 8 * 1024 * 1024
    static let cropLimit = 8 * 1024 * 1024
    static let diffThreshold = 0.02
    static let sizeDiffThreshold = 0.08

    /// `__wexPick(x, y, w, h)` picks the smallest element covering at least 80% of the box (in the
    /// window's viewport pixels), looking inside iframes and returning its rect with iframe offsets
    /// added. `__wexUnder`, `__wexPickRect` and `__wexPickInfo` all share `__wexPick`.
    static let under = """
        window.__wexPick=function(x,y,w,h){var d=document,ox=0,oy=0,e=null;
        for(var depth=0;depth<6;depth++){var at=d.elementFromPoint(x+w/2-ox,y+h/2-oy);if(!at)break;e=at;
        if(at.tagName==='IFRAME'){try{var r=at.getBoundingClientRect();if(!at.contentDocument)break;ox+=r.left;oy+=r.top;d=at.contentDocument;continue}catch(_){break}}break}
        while(e&&e.parentElement){var b=e.getBoundingClientRect();if(b.width*b.height>=0.8*w*h)break;e=e.parentElement}
        if(!e)return null;var b=e.getBoundingClientRect();return {el:e,rect:[b.left+ox,b.top+oy,b.width,b.height]}};
        window.__wexUnder=function(x,y,w,h){var p=window.__wexPick(x,y,w,h);
        return p?(p.el.innerText||p.el.textContent||'').replace(/\\s+/g,' ').trim().slice(0,240):''};
        window.__wexPickRect=function(x,y,w,h){var p=window.__wexPick(x,y,w,h);return p?p.rect:null};
        window.__wexPickInfo=function(x,y,w,h){var p=window.__wexPick(x,y,w,h);if(!p)return null;
        var e=p.el,tag=(e.tagName||'').toLowerCase(),cls=[].slice.call(e.classList||[]);
        var segs=[],cur=e;for(var i=0;i<4&&cur&&cur.nodeType===1;i++){var s=(cur.tagName||'').toLowerCase();
        if(cur.id){segs.unshift(s+'#'+cur.id);break}var cs=[].slice.call(cur.classList||[]).slice(0,2);
        if(cs.length)s+='.'+cs.join('.');segs.unshift(s);cur=cur.parentElement}
        var seen=(e.innerText||e.textContent||'').replace(/\\s+/g,' ').trim().slice(0,240);
        var html=(e.outerHTML||'').slice(0,16000);
        return {tag:tag,classes:cls,path:segs.join(' > '),html:html,rect:p.rect,seen:seen}};
        window.__wexWhere=function(x,y,w,h){var d=document,ox=0,oy=0,out=[],name='';
        var pick='[aria-selected="true"],[aria-pressed="true"],[aria-current]:not([aria-current="false"]),.is-active,.active,.selected,.current,.on';
        for(var depth=0;depth<6;depth++){var seen=[];[].forEach.call(d.querySelectorAll(pick),function(el){
        if(!el.getClientRects().length)return;var t=(el.innerText||'').replace(/\\s+/g,' ').trim();
        if(t.length>1&&t.length<=30&&seen.indexOf(t)<0&&seen.length<5)seen.push(t)});
        var level=[name].concat(seen).filter(function(t){return t}).join(' · ');if(level)out.push(level);
        var at=d.elementFromPoint(x+w/2-ox,y+h/2-oy);if(!at||at.tagName!=='IFRAME')break;
        try{var r=at.getBoundingClientRect();if(!at.contentDocument)break;ox+=r.left;oy+=r.top;name=at.title||'';d=at.contentDocument}catch(_){break}}
        return out.join(' › ').slice(0,300)};
        """

    /// `__wexSamePlace(saved, now)`: whether the screen `now` still has every tab, state and round that
    /// was selected where the mark was drawn, level by level (" › " splits levels, " · " the selections).
    /// Each must match whole, so "Working · R5" isn't "Rich reply · R5" or "Working · R4".
    static let samePlace = """
        window.__wexSamePlace=function(saved,now){
        var lv=function(t){return (t||'').split(' › ').map(function(l){return l.split(' · ').map(function(s){
        return s.replace(/\\s+/g,' ').trim().toLowerCase()}).filter(function(s){return s})})};
        var a=lv(saved),b=lv(now);if(a.length>b.length)return false;
        return a.every(function(l,i){return l.every(function(s){return b[i].indexOf(s)>=0})})};
        """

    /// `__wexFind(path, seen, place)`: finds a previously marked element in the new round, first by
    /// CSS path inside the frame for the same alternative, falling back to best word match with `seen`.
    static let find = """
        window.__wexFind=function(path,seen,place){
        var base=function(t){return (t||'').trim().replace(/\\s+r\\d+$/i,'').trim().toLowerCase()};
        var words=function(t){var m=(t||'').toLowerCase().split(/[^a-z0-9]+/).filter(function(x){return x.length>2});
        var u=[];m.forEach(function(x){if(u.indexOf(x)<0)u.push(x)});return u};
        var tw=words(seen);
        var score=function(el){if(!tw.length)return 0;var ew=words(el.innerText||el.textContent||'');
        if(!ew.length)return 0;var hits=tw.filter(function(x){return ew.indexOf(x)>=0}).length;
        if(hits<tw.length*0.5)return 0;return (2*hits)/(tw.length+ew.length)};
        var vis=function(el){var b=el.getBoundingClientRect();return b.width>0&&b.height>0?b:null};
        var levels=(place||'').split(' › ').map(function(s){return s.trim()}).filter(Boolean);
        var frameLevel=levels.length>1?levels[1]:(levels[0]||'');
        var target=base(frameLevel.split(' · ')[0]||'');
        var frames=[];var collect=function(d,ox,oy,depth){if(depth>5)return;
        [].forEach.call(d.querySelectorAll('iframe'),function(f){try{var r=f.getBoundingClientRect();
        if(!f.contentDocument||r.width<=0||r.height<=0)return;
        frames.push({doc:f.contentDocument,ox:ox+r.left,oy:oy+r.top,title:f.title||'',base:base(f.title||'')});
        collect(f.contentDocument,ox+r.left,oy+r.top,depth+1)}catch(_){}})};
        collect(document,0,0,0);
        var scopes=[];
        if(frames.length){
        var exact=target?frames.filter(function(f){return f.base===target}):[];
        var partial=(!exact.length&&target)?frames.filter(function(f){return f.base&&(f.base.indexOf(target)>=0||target.indexOf(f.base)>=0)}):[];
        scopes=exact.length?exact:(partial.length?partial:(target?[]:frames));
        }else{scopes=[{doc:document,ox:0,oy:0}]}
        var pickIn=function(sc){var d=sc.doc,el=null,by=null;
        if(path){try{var ms=[].filter.call(d.querySelectorAll(path),function(x){return vis(x)});
        if(ms.length===1){el=ms[0];by='path'}
        else if(ms.length>1){ms.sort(function(a,b){return score(b)-score(a)});el=ms[0];by='path'}}catch(_){}}
        if(!el&&tw.length&&d.body){var best=null,bestS=0,bestA=1e18;
        [].forEach.call(d.body.querySelectorAll('*'),function(x){
        if(/^(SCRIPT|STYLE|NOSCRIPT|SVG|PATH)$/.test(x.tagName))return;
        var b=vis(x);if(!b)return;var s=score(x);if(s<=0)return;var a=b.width*b.height;
        if(s>bestS+0.001||(Math.abs(s-bestS)<=0.001&&a<bestA)){best=x;bestS=s;bestA=a}});
        if(best){el=best;by='words'}}
        if(!el)return null;var b=el.getBoundingClientRect();
        var vh=(d.defaultView||window).innerHeight;
        if(b.top<0||b.bottom>vh){try{el.scrollIntoView({block:'nearest',inline:'nearest'});b=el.getBoundingClientRect()}catch(_){}}
        return {innerWidth:innerWidth,rect:[b.left+sc.ox,b.top+sc.oy,b.width,b.height],matchedBy:by}};
        for(var i=0;i<scopes.length;i++){var hit=pickIn(scopes[i]);if(hit)return JSON.stringify(hit)}
        return null};
        """

    let page: URL
    @Published private(set) var notes: [Note] = []
    /// Dragging boxes over the page.
    @Published var marking = false
    /// The page's drafts, read when a box is dragged: the note's Apply to.
    @Published var drafts: [Draft] = []
    /// A box just dragged, waiting for its note.
    @Published var draft: Note? {
        didSet { if draft == nil { pendingPick = nil } }
    }
    /// What Reshoot or Verify reported, shown in the bar.
    @Published var said: String?
    /// Sticky `said` messages stay until clicked.
    @Published private(set) var saidSticky = false
    /// Draw and read trace metadata held until the draft is saved or dropped.
    var pendingPick: Pick?
    /// Draws the notes on the page again.
    var redraw: () -> Void = {}
    /// Asks the page's agent (WexPageAgent) for `text`, which makes `changes`; `notes` is the file of notes
    /// sent with it. False when it couldn't start.
    var send: (_ text: String, _ changes: [WexPageAgent.Change], _ notes: URL?) -> Bool = { _, _, _ in false }
    /// Who approved the design, kept as `<name>.approvals.json` beside the page.
    @Published private(set) var approvals: [Approval] = []
    /// The pointer is on the approval, which offers to take it back. Here, not in the bar: the bar's size follows it.
    @Published var undoing = false
    /// The draft of the Build just sent ("" on a page without drafts), while its line shows: it can be cancelled.
    @Published private(set) var building: String?
    /// Approvals a design needs before it can be built.
    static let approvalsNeeded = 1
    /// Types a message into the terminal the page is listed under: that terminal's name, or nil.
    var sendToMaker: (_ text: String) -> String? = { _ in nil }
    /// Loads the page again.
    var reload: () -> Void = {}
    /// Opens the page agent's work as a terminal on the canvas.
    var watch: () -> Void = {}
    /// What the page's agent is on, then what waits behind it.
    @Published private(set) var asks: [WexPageAgent.Ask] = []
    var working: Bool { !asks.isEmpty }
    /// The pointer is on the progress icon or its list. Here, not in the bar: the popup sizes the bar when this changes.
    @Published var peeking = false
    private var following: Set<AnyCancellable> = []
    /// A reload waits for the note being written.
    private var reloadWaits = false
    /// What was showing before a reload, as JSON for `showAgain`.
    private var showing: String?
    /// Captures a PNG snapshot of a view-point rect on the page's web view.
    var snapshot: ((NSRect, @escaping (Data?) -> Void) -> Void)?
    /// Runs JavaScript on the page's web view.
    var evaluate: ((String, @escaping (Any?) -> Void) -> Void)?
    /// Current width of the page's web view in points.
    var viewWidth: () -> Double = { 0 }
    private var verifyToken = 0
    private weak var web: WKWebView?
    private var draftsHandler: WexDraftsHandler?

    init(page: URL) {
        self.page = page
        notes = BoundedFile.read(Self.file(for: page), limit: 8 * 1024 * 1024)
            .flatMap { try? JSONDecoder().decode([Note].self, from: $0) }?.filter(\.valid) ?? []
        approvals = BoundedFile.read(Self.approvalsFile(for: page), limit: 64 * 1024)
            .flatMap { try? JSONDecoder().decode([Approval].self, from: $0) } ?? []
    }

    static func approvalsFile(for page: URL) -> URL {
        page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".approvals.json")
    }

    var approved: Bool { !approvals.isEmpty }

    var canBuild: Bool { approvals.count >= Self.approvalsNeeded }

    func approve() {
        guard !approved else { return }
        setApprovals([Approval(at: Date())])
    }

    /// Takes the approval back: the button is Approve again.
    func unapprove() {
        undoing = false
        setApprovals([])
    }

    private func setApprovals(_ next: [Approval]) {
        let url = Self.approvalsFile(for: page)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil,
              let data = try? JSONEncoder().encode(next), (try? data.write(to: url, options: .atomic)) != nil else {
            return show("The approval couldn't be saved")
        }
        approvals = next
    }

    /// Asks the terminal that made the page to build the draft showing.
    func build() {
        guard canBuild else { return }
        current { [weak self] draft in
            guard let self else { return }
            if draft == "" { return self.show("Show one draft to build it") }
            // The page says which: only a plain id is typed into a terminal.
            if let draft, !Self.isPlain(draft) { return self.show("This draft's id can't be sent") }
            let name = self.sendToMaker(Self.buildMessage(page: self.page, draft: draft, good: self.made.good?[draft ?? ""] ?? [:]))
            self.show(name.map { "Build sent to \($0)" } ?? "No agent is running in the terminal that made this page", sticky: name != nil)
            self.building = name == nil ? nil : draft ?? ""
        }
    }

    /// Tells the terminal that got the Build to stop. It may have started: what it changed stays, for the owner to judge.
    func cancelBuild() {
        guard let draft = building else { return }
        let name = sendToMaker(Self.cancelMessage(page: page, draft: draft.isEmpty ? nil : draft))
        show(name.map { "Told \($0) to stop" } ?? "No agent is running in the terminal that made this page")
    }

    static func cancelMessage(page: URL, draft: String?) -> String {
        "Cancel the build of the UI design \(Ghostty.Shell.quote(page.path))" + (draft.map { ", draft \($0)" } ?? "")
            + ": the owner took it back. Stop working on it and start nothing new for it. Don't undo or delete what's "
            + "already changed: say what that is, and ask the owner whether to keep it."
    }

    nonisolated static func isPlain(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9._-]{1,80}\z"#, options: .regularExpression) != nil
    }

    static func buildMessage(page: URL, draft: String?, good: [String: String] = [:]) -> String {
        // A state marked "looks good" is built from its own copy: the round may have moved on since.
        let states = good.filter { isPlain($0.key) }.sorted { $0.key < $1.key }
            .map { "\($0.key) from \(Ghostty.Shell.quote(GoodDoc.file($0.value, for: page).path))" }
        let kept = states.isEmpty ? "" : " Build these states from the copies the owner approved instead: " + states.joined(separator: ", ") + "."
        return "Build the UI design \(Ghostty.Shell.quote(page.path)): the owner approved it. Build "
            + (draft.map { "the draft with id \($0), its newest round," } ?? "it")
            + " for real, and match the design." + kept
    }

    static func file(for page: URL) -> URL {
        page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".notes.json")
    }

    static func draftsFile(for page: URL) -> URL {
        page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".drafts.json")
    }

    /// The note's words once it's warped from the draft it was drawn on: they say where it came from.
    static func warped(_ text: String, keep: Bool, from: String) -> String {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let first = words.first else {
            return keep ? "Keep this exactly as it is on \(from)" : "Bring this over from \(from), and rework it, your call how"
        }
        return first.uppercased() + words.dropFirst() + ", from \(from)"
    }

    static func traceFile(for page: URL) -> URL {
        page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".trace.jsonl")
    }

    static func traceFolder(for page: URL) -> URL {
        page.deletingLastPathComponent().appendingPathComponent(page.deletingPathExtension().lastPathComponent + ".trace")
    }

    static func cropFile(for page: URL, note id: UUID, suffix: String = "drawn") -> URL {
        traceFolder(for: page).appendingPathComponent("\(id.uuidString)-\(suffix).png")
    }

    /// Cuts an element's outerHTML to a compact one-line snippet (at most `limit` characters),
    /// trimming long attribute values and long text runs while keeping tags, ids and classes.
    static func snippet(from html: String, limit: Int = 600) -> String {
        var text = html.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        text = trimMatches(in: text, pattern: "([a-zA-Z0-9_:-]+=)(\"[^\"]{48,}\"|'[^']{48,}')") { full, groups in
            guard groups.count == 2 else { return full }
            let val = groups[1]
            let quote = String(val.prefix(1))
            let inner = val.dropFirst().dropLast()
            return groups[0] + quote + String(inner.prefix(40)) + "…" + quote
        }
        text = trimMatches(in: text, pattern: ">([^<]{80,})<") { full, groups in
            guard groups.count == 1 else { return full }
            return ">" + String(groups[0].prefix(72)).trimmingCharacters(in: .whitespaces) + "…<"
        }
        guard text.count > limit else { return text }
        return String(text.prefix(max(limit - 1, 0))) + "…"
    }

    private static func trimMatches(in source: String, pattern: String, transform: (String, [String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return source }
        let ns = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return source }
        var out = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let full = ns.substring(with: match.range)
            var groups: [String] = []
            for idx in 1..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            out += transform(full, groups)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            out += ns.substring(from: cursor)
        }
        return out
    }

    /// Scales both PNGs to 64×64 grayscale and compares their mean pixel difference and relative size.
    static func compareImages(_ first: Data, _ second: Data) -> ImageComparison? {
        guard let cgA = NSBitmapImageRep(data: first)?.cgImage,
              let cgB = NSBitmapImageRep(data: second)?.cgImage,
              cgA.width > 0, cgA.height > 0, cgB.width > 0, cgB.height > 0 else { return nil }
        let dw = abs(Double(cgA.width - cgB.width)) / Double(max(cgA.width, cgB.width))
        let dh = abs(Double(cgA.height - cgB.height)) / Double(max(cgA.height, cgB.height))
        let sizeDiff = max(dw, dh)
        let sizeChanged = (abs(cgA.width - cgB.width) > 4 && dw > sizeDiffThreshold)
            || (abs(cgA.height - cgB.height) > 4 && dh > sizeDiffThreshold)
        guard let grayA = grayscaleBytes(cgA, size: 64),
              let grayB = grayscaleBytes(cgB, size: 64) else { return nil }
        var total = 0
        for i in 0..<grayA.count {
            total += abs(Int(grayA[i]) - Int(grayB[i]))
        }
        let meanDiff = Double(total) / (Double(grayA.count) * 255.0)
        let roundedDiff = (meanDiff * 10_000).rounded() / 10_000
        let roundedSize = (sizeDiff * 10_000).rounded() / 10_000
        return ImageComparison(same: !sizeChanged && meanDiff < diffThreshold, diff: roundedDiff, sizeDiff: roundedSize)
    }

    private static func grayscaleBytes(_ image: CGImage, size: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: size * size)
        let space = CGColorSpaceCreateDeviceGray()
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(data: base, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return false
            }
            ctx.interpolationQuality = .medium
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return ok ? bytes : nil
    }

    func save(_ note: Note) {
        guard note.valid else { return }
        let pick = pendingPick?.noteID == note.id ? pendingPick : nil
        notes.append(note)
        let cropName = captureCrop(for: note, pick: pick)
        if let pick {
            recordTrace(note: note.id, step: "draw",
                        input: DrawIn(viewBox: pick.viewBox, zoom: pick.zoom, scrollX: pick.scrollX, scrollY: pick.scrollY),
                        output: DrawOut(pageBox: pick.pageBox))
            recordTrace(note: note.id, step: "read",
                        input: ReadIn(viewportBox: pick.viewportBox),
                        output: ReadOut(tag: pick.tag, classes: pick.classes, path: pick.path, snippet: pick.snippet,
                                        rect: pick.elementRect, seen: pick.seen, place: pick.place, crop: cropName))
        }
        recordTrace(note: note.id, step: "save",
                    input: SaveIn(keep: note.keep, text: note.text),
                    output: SaveOut(file: Self.file(for: page).lastPathComponent, count: notes.count))
        pendingPick = nil
        draft = nil
        write()
    }

    private func captureCrop(for note: Note, pick: Pick?) -> String? {
        guard let pick, let snapshot else { return nil }
        let fallback = NSRect(x: pick.viewBox.x, y: pick.viewBox.y, width: pick.viewBox.w, height: pick.viewBox.h)
        let rect = pick.elementViewRect ?? fallback
        guard rect.width > 0, rect.height > 0 else { return nil }
        let cropURL = Self.cropFile(for: page, note: note.id)
        let limit = Self.cropLimit
        snapshot(rect) { png in
            guard let png else { return }
            Self.writeRegularFile(png, to: cropURL, limit: limit)
        }
        return Self.traceFolder(for: page).lastPathComponent + "/" + cropURL.lastPathComponent
    }

    /// The page keeps the drafts it makes through Wex: what it saved is back before its own script runs,
    /// and each change is written beside it.
    func attach(_ web: WKWebView) {
        detach()
        self.web = web
        let handler = WexDraftsHandler(limit: 64 * 1024) { [weak self] data in self?.saveDrafts(data) }
        web.configuration.userContentController.add(handler, name: WexDraftsHandler.name)
        draftsHandler = handler
        let good = WexDraftsHandler(limit: GoodDoc.limit) { [weak self] data in self?.saveGood(data) }
        web.configuration.userContentController.add(good, name: WexDraftsHandler.goodName)
        injectDrafts()
    }

    func detach() {
        guard let web, draftsHandler != nil else { return }
        web.configuration.userContentController.removeScriptMessageHandler(forName: WexDraftsHandler.name)
        web.configuration.userContentController.removeScriptMessageHandler(forName: WexDraftsHandler.goodName)
        web.configuration.userContentController.removeAllUserScripts()
        draftsHandler = nil
    }

    /// The drafts made on the page so far.
    var made: MadeDrafts { Self.made(for: page) }

    static func made(for page: URL) -> MadeDrafts {
        BoundedFile.read(draftsFile(for: page), limit: 64 * 1024).flatMap(MadeDrafts.parse) ?? MadeDrafts()
    }

    private func injectDrafts() {
        guard let web else { return }
        let scripts = web.configuration.userContentController
        scripts.removeAllUserScripts()
        let made = self.made
        guard !made.isEmpty, let data = try? JSONEncoder().encode(made), let json = String(data: data, encoding: .utf8) else { return }
        // The copies too: one marked while the page's agent worked came after its last build.
        var docs: [String: String] = [:], left = GoodDoc.limit
        for id in Set((made.good ?? [:]).values.flatMap(\.values)) {
            guard let doc = BoundedFile.read(GoodDoc.file(id, for: page), limit: left) else { continue }
            left -= doc.count
            docs[id] = String(data: doc, encoding: .utf8)
        }
        let kept = (try? JSONEncoder().encode(docs)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        scripts.addUserScript(WKUserScript(source: "window.__wexDraftsSaved=\(json);window.__wexGoodDocs=\(kept);",
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// Kept before the mark that names it: the page sends the copy first.
    func saveGood(_ data: Data) {
        guard let doc = try? JSONDecoder().decode(GoodDoc.self, from: data), GoodDoc.isID(doc.id) else { return }
        let url = GoodDoc.file(doc.id, for: page), folder = url.deletingLastPathComponent()
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for path in [folder.path, url.path] where (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil { return }
        let html = Data(doc.html.utf8)
        let kept = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let size = kept.reduce(html.count) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard kept.count < GoodDoc.countLimit, size <= GoodDoc.folderLimit else {
            return show("This page keeps too many copies: unmark a state first", sticky: true)
        }
        try? html.write(to: url, options: .atomic)
    }

    func saveDrafts(_ data: Data) {
        guard let made = MadeDrafts.parse(data), let out = try? JSONEncoder().encode(made) else { return }
        let url = Self.draftsFile(for: page)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else { return }
        try? out.write(to: url, options: .atomic)
        injectDrafts()
    }

    private struct CopyRead: Decodable {
        struct Made: Decodable { var id: String }
        var made: Made
        var list: [Draft]
    }

    /// Copies the draft showing into a new one, from a note's Apply to: the new draft, once the page made it.
    func copyDraft(_ done: @escaping (Draft?) -> Void) {
        guard let evaluate else { return done(nil) }
        let js = "window.__wexCopyDraft?JSON.stringify({made:window.__wexCopyDraft(),list:window.__wexDraftList()}):null"
        evaluate(js) { [weak self] value in
            guard let self, let json = value as? String, let data = json.data(using: .utf8),
                  let read = try? JSONDecoder().decode(CopyRead.self, from: data) else { return done(nil) }
            self.drafts = read.list
            done(read.list.first { $0.id == read.made.id })
        }
    }

    /// A note applied to another draft: its box fades on the draft it was drawn on, "Warped to <draft>"
    /// shows in the middle, and that draft's tab pulses.
    func warp(_ note: Note) {
        guard let evaluate, let id = note.draft, let name = note.draftName,
              let data = try? JSONEncoder().encode([name, id]), let names = String(data: data, encoding: .utf8) else { return }
        let js = """
            (function(b,n){var d=document.createElement('div');
            d.style.cssText='position:absolute;z-index:2147483647;pointer-events:none;box-sizing:border-box;border-radius:6px;border:2px solid #9B8AFB;background:rgba(155,138,251,.12);left:'+b[0]+'px;top:'+b[1]+'px;width:'+b[2]+'px;height:'+b[3]+'px';
            document.body.appendChild(d);d.animate([{opacity:1},{opacity:1,offset:.35},{opacity:0,transform:'scale(.96)'}],{duration:950,easing:'ease-in',fill:'forwards'}).onfinish=function(){d.remove()};
            var p=document.createElement('div');p.textContent='Warped to '+n[0];
            p.style.cssText='position:fixed;left:50%;top:45%;transform:translate(-50%,-50%);z-index:2147483647;pointer-events:none;padding:9px 16px;border-radius:999px;background:rgba(23,21,27,.96);border:1px solid #6E56CF;color:#fff;font:600 13px -apple-system,system-ui,sans-serif;box-shadow:0 6px 14px rgba(0,0,0,.45);opacity:0';
            document.body.appendChild(p);p.animate([{opacity:0,transform:'translate(-50%,-50%) scale(.96)'},{opacity:1,transform:'translate(-50%,-50%) scale(1)',offset:.18},{opacity:1,offset:.75},{opacity:0,transform:'translate(-50%,-50%) scale(1)'}],{duration:1400,easing:'ease-out',fill:'forwards'}).onfinish=function(){p.remove()};
            var t=document.querySelector('[data-alt="'+(window.CSS&&CSS.escape?CSS.escape(n[1]):n[1])+'"]');
            if(t)setTimeout(function(){t.animate([{boxShadow:'0 0 0 0 rgba(110,86,207,.85)'},{boxShadow:'0 0 0 9px rgba(110,86,207,0)'}],{duration:900,easing:'ease-out'})},500)
            })([\(note.x),\(note.y),\(note.w),\(note.h)],\(names))
            """
        evaluate(js) { _ in }
    }

    func remove(_ note: Note) {
        notes.removeAll { $0.id == note.id }
        write()
    }

    /// Called when the page finishes loading or reloading: redraws marks and verifies any pending sent batch.
    func pageLoaded() {
        redraw()
        showAgain()
        verifyToken += 1
        let token = verifyToken
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, self.verifyToken == token else { return }
            await self.verifyPending()
        }
    }

    /// Shows what the page's agent is on, and loads the page again when it's done.
    func follow(_ agent: WexPageAgent) {
        let path = page.path
        following.removeAll()
        agent.$asks.map { $0.filter { $0.page.path == path } }.removeDuplicates()
            .sink { [weak self] in self?.asks = $0 }
            .store(in: &following)
        agent.finished.filter { $0.page.path == path }.sink { [weak self] in self?.done($0) }.store(in: &following)
        agent.adopt(page)
    }

    private func done(_ outcome: WexPageAgent.Outcome) {
        if outcome.failed {
            notes = BoundedFile.read(Self.file(for: page), limit: 8 * 1024 * 1024)
                .flatMap { try? JSONDecoder().decode([Note].self, from: $0) }?.filter(\.valid) ?? []
            redraw()
            show("The page's agent stopped before it was done" + (outcome.notesBack ? ". Your notes are back." : ""), sticky: true)
        } else if !outcome.changed {
            show("The page's agent changed nothing", sticky: true)
        }
        guard outcome.changed else { return }
        if draft != nil || marking { reloadWaits = true } else { reloadHere() }
    }

    /// A reload held back while the owner marked or wrote a note.
    func reloadIfWaiting() {
        guard reloadWaits, draft == nil, !marking else { return }
        reloadWaits = false
        reloadHere()
    }

    /// Loads the page again on the same draft (or Compare), state, size and theme, scrolled to the same place.
    private func reloadHere() {
        guard let evaluate else { return reload() }
        evaluate("""
            window.__wexView?JSON.stringify(window.__wexView()):JSON.stringify({x:scrollX,y:scrollY,draft:window.__wexCurrentDraft?window.__wexCurrentDraft():null,
            compare:!!document.querySelector('#btnCompare[aria-pressed="true"]'),
            on:["state","size","theme"].map(function(k){var b=document.querySelector('.topbar [data-'+k+'][aria-pressed="true"]');
            return b?[k,b.getAttribute('data-'+k)]:null}).filter(Boolean)})
            """) { [weak self] value in
            self?.showing = value as? String
            self?.reload()
        }
    }

    private func showAgain() {
        guard let showing else { return }
        self.showing = nil
        evaluate?("""
            (function(was){if(window.__wexShow)return window.__wexShow(was);var press=function(k,v){var b=[].find.call(document.querySelectorAll('[data-'+k+']'),
            function(e){return e.getAttribute('data-'+k)===v&&e.closest('.topbar,.draft-strip')});if(b&&b.getAttribute('aria-pressed')!=='true')b.click()};
            if(was.draft)press('alt',was.draft);was.on.forEach(function(p){press(p[0],p[1])});
            var c=document.querySelector('#btnCompare[aria-pressed="false"]');if(was.compare&&c)c.click();scrollTo(was.x,was.y)})(\(showing));0
            """) { _ in }
    }

    /// The draft showing, by id: "" while comparing, nil on a page without drafts.
    private func current(_ then: @escaping (String?) -> Void) {
        guard let evaluate else { return then(nil) }
        evaluate("window.__wexCurrentDraft?(window.__wexCurrentDraft()||''):null") { then($0 as? String) }
    }

    /// The name of the draft with this id.
    private func label(of draft: String?, _ then: @escaping (String?) -> Void) {
        guard let evaluate, let draft, let data = try? JSONEncoder().encode([draft]),
              let id = String(data: data, encoding: .utf8) else { return then(nil) }
        evaluate("((window.__wexDraftList?window.__wexDraftList():[]).filter(function(d){return d.id===\(id)[0]})[0]||{}).label||null") {
            then($0 as? String)
        }
    }

    /// Notes sent with an ask that failed go back on the page, before any drawn since.
    static func giveBack(_ sent: URL, to page: URL) {
        let read = { (url: URL) -> [Note] in
            BoundedFile.read(url, limit: 8 * 1024 * 1024).flatMap { try? JSONDecoder().decode([Note].self, from: $0) } ?? []
        }
        let back = read(sent), since = read(file(for: page))
        guard !back.isEmpty, let data = try? JSONEncoder().encode(back + since) else { return }
        try? data.write(to: file(for: page), options: .atomic)
    }

    /// Verifies the latest unchecked `<page>.notes.sent-N.json` batch once the page has changed since send.
    func verifyPending() async {
        let trace = readTraceState()
        guard let batch = latestUncheckedBatch(excluding: trace.verifiedBatches) else { return }
        if let sentHash = trace.sendHashByBatch[batch.url.lastPathComponent],
           let currentHash = Self.fileHash(page), sentHash == currentHash {
            return
        }
        let validNotes = batch.notes.filter(\.valid)
        guard !validNotes.isEmpty else { return }

        var keptSame = 0
        var keptChanged = 0
        var missingReceipts = 0

        for note in validNotes {
            let outcome = await verifyNote(note, batchName: batch.url.lastPathComponent)
            if note.keep {
                if outcome { keptSame += 1 } else { keptChanged += 1 }
            }
            let missing = recordMissingReceipts(for: note, batchName: batch.url.lastPathComponent,
                                                understood: trace.understood, redrawn: trace.redrawn)
            if missing { missingReceipts += 1 }
        }

        if let text = Self.verifySummary(keptSame: keptSame, keptChanged: keptChanged, missingReceipts: missingReceipts) {
            show(text, sticky: true)
        }
    }

    private func verifyNote(_ note: Note, batchName: String) async -> Bool {
        let expected = note.keep ? "same" : "changed"
        let found = await findElement(for: note)
        guard let found, found.rect.count == 4, found.innerWidth > 0 else {
            recordTrace(note: note.id, step: "verify",
                        input: VerifyIn(batch: batchName, expected: expected, matchedBy: nil),
                        output: VerifyOut(same: false, diff: nil, sizeDiff: nil, crop: nil))
            return false
        }
        let width = viewWidth()
        let scale = width > 0 ? width / found.innerWidth : 1
        let viewRect = NSRect(x: found.rect[0] * scale, y: found.rect[1] * scale,
                              width: found.rect[2] * scale, height: found.rect[3] * scale)
        var cropName: String?
        var redrawnData: Data?
        if let snapshot, viewRect.width > 0, viewRect.height > 0 {
            redrawnData = await withCheckedContinuation { cont in
                snapshot(viewRect) { cont.resume(returning: $0) }
            }
            if let png = redrawnData {
                let url = Self.cropFile(for: page, note: note.id, suffix: "redrawn")
                Self.writeRegularFile(png, to: url, limit: Self.cropLimit)
                cropName = Self.traceFolder(for: page).lastPathComponent + "/" + url.lastPathComponent
            }
        }
        let drawnData = BoundedFile.read(Self.cropFile(for: page, note: note.id, suffix: "drawn"), limit: Self.cropLimit)
        let cmp = (drawnData.flatMap { d in redrawnData.flatMap { r in Self.compareImages(d, r) } })
        let same = cmp?.same ?? false
        recordTrace(note: note.id, step: "verify",
                    input: VerifyIn(batch: batchName, expected: expected, matchedBy: found.matchedBy),
                    output: VerifyOut(same: same, diff: cmp?.diff, sizeDiff: cmp?.sizeDiff, crop: cropName))
        return same
    }

    private func findElement(for note: Note) async -> FindResult? {
        guard let evaluate else { return nil }
        let args = [note.path ?? "", note.seen ?? "", note.place ?? ""]
        guard let argData = try? JSONEncoder().encode(args),
              let argJSON = String(data: argData, encoding: .utf8) else { return nil }
        let js = "if(!window.__wexFind){" + Self.find + "}(function(a){return window.__wexFind(a[0],a[1],a[2])})(\(argJSON))"
        let raw: Any? = await withCheckedContinuation { cont in
            evaluate(js) { cont.resume(returning: $0) }
        }
        guard let json = raw as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(FindResult.self, from: data)
    }

    private func recordMissingReceipts(for note: Note, batchName: String,
                                       understood: Set<String>, redrawn: Set<String>) -> Bool {
        let key = note.id.uuidString.lowercased()
        var missing = false
        if !understood.contains(key) {
            recordTrace(note: note.id, step: "receipt", input: ReceiptIn(batch: batchName), output: "missing understand")
            missing = true
        }
        if !redrawn.contains(key) {
            recordTrace(note: note.id, step: "receipt", input: ReceiptIn(batch: batchName), output: "missing redraw")
            missing = true
        }
        return missing
    }

    static func verifySummary(keptSame: Int, keptChanged: Int, missingReceipts: Int) -> String? {
        var keepPart: String?
        if keptSame > 0 && keptChanged > 0 {
            keepPart = "Checked: \(keptSame) kept \(keptSame == 1 ? "part" : "parts") the same, \(keptChanged) changed"
        } else if keptSame > 0 {
            keepPart = "Checked: \(keptSame) kept \(keptSame == 1 ? "part" : "parts") the same"
        } else if keptChanged > 0 {
            keepPart = "\(keptChanged) kept \(keptChanged == 1 ? "part" : "parts") changed"
        }
        let receiptPart = missingReceipts > 0
            ? "\(missingReceipts) \(missingReceipts == 1 ? "mark" : "marks") not acknowledged"
            : nil
        let parts = [keepPart, receiptPart].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return "Checked: all marks acknowledged"
    }

    private struct TraceState {
        var verifiedBatches: Set<String> = []
        var sendHashByBatch: [String: String] = [:]
        var understood: Set<String> = []
        var redrawn: Set<String> = []
    }

    private func readTraceState() -> TraceState {
        var state = TraceState()
        guard let data = BoundedFile.read(Self.traceFile(for: page), limit: Self.traceLimit),
              let text = String(data: data, encoding: .utf8) else { return state }
        for line in text.split(separator: "\n") {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let step = obj["step"] as? String else { continue }
            let who = obj["who"] as? String
            if step == "verify", let input = obj["in"] as? [String: Any], let batch = input["batch"] as? String {
                state.verifiedBatches.insert(batch)
            } else if step == "send", let input = obj["in"] as? [String: Any],
                      let filePath = input["file"] as? String, let hash = input["pageHash"] as? String {
                state.sendHashByBatch[URL(fileURLWithPath: filePath).lastPathComponent] = hash
            } else if who == "agent", let noteID = obj["note"] as? String {
                let key = noteID.lowercased()
                if step == "understand" { state.understood.insert(key) }
                if step == "redraw" { state.redrawn.insert(key) }
            }
        }
        return state
    }

    private struct SentBatch {
        var index: Int
        var url: URL
        var notes: [Note]
    }

    private func latestUncheckedBatch(excluding verified: Set<String>) -> SentBatch? {
        let dir = page.deletingLastPathComponent()
        let prefix = page.deletingPathExtension().lastPathComponent + ".notes.sent-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        var candidates: [(Int, URL)] = []
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".json") && !verified.contains(name) {
            let mid = name.dropFirst(prefix.count).dropLast(5)
            if let num = Int(mid) {
                candidates.append((num, dir.appendingPathComponent(name)))
            }
        }
        candidates.sort { $0.0 > $1.0 }
        for (index, url) in candidates {
            if let data = BoundedFile.read(url, limit: 8 * 1024 * 1024),
               let decoded = try? JSONDecoder().decode([Note].self, from: data), !decoded.isEmpty {
                return SentBatch(index: index, url: url, notes: decoded)
            }
        }
        return nil
    }

    private static func fileHash(_ url: URL) -> String? {
        guard let data = BoundedFile.read(url, limit: 16 * 1024 * 1024) else { return nil }
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func dismissSaid() {
        said = nil
        building = nil
        saidSticky = false
    }

    private func write() {
        let url = Self.file(for: page)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else { return }
        if let data = try? JSONEncoder().encode(notes) { try? data.write(to: url, options: .atomic) }
        redraw()
    }

    private func recordTrace<In: Encodable, Out: Encodable>(note: UUID?, step: String, input: In, output: Out) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let line = TraceLine(at: Date().ISO8601Format(), note: note?.uuidString, step: step, who: "code",
                             input: input, output: output)
        guard var data = try? encoder.encode(line) else { return }
        data.append(0x0A)
        Self.appendLine(data, to: Self.traceFile(for: page), limit: Self.traceLimit)
    }

    private static func appendLine(_ data: Data, to url: URL, limit: Int) {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              Int(info.st_size) + data.count <= limit else { return }
        writeAll(data, to: fd)
    }

    private static func writeRegularFile(_ data: Data, to url: URL, limit: Int) {
        guard data.count <= limit else { return }
        let dir = url.deletingLastPathComponent()
        var dirInfo = stat()
        if lstat(dir.path, &dirInfo) == 0 {
            guard dirInfo.st_mode & S_IFMT == S_IFDIR else { return }
        } else if mkdir(dir.path, 0o755) != 0 {
            return
        }
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        writeAll(data, to: fd)
    }

    private static func writeAll(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    return
                }
                written += n
            }
        }
    }

    /// A name beside `file` that isn't taken: `<name>.<tag>-1.json`, `-2`, …
    private func spare(_ file: URL, _ tag: String) -> URL {
        let base = file.deletingPathExtension().path
        var index = 1
        while FileManager.default.fileExists(atPath: "\(base).\(tag)-\(index).json") { index += 1 }
        return URL(fileURLWithPath: "\(base).\(tag)-\(index).json")
    }

    /// Asks the page's agent for another take: the same brief with no notes, else with them. The notes go
    /// with it, kept in a file of their own, and the page starts clean.
    func reshoot() {
        let sent = notes.filter(\.valid)
        guard sent.isEmpty else { return hand(sent, tag: "sent", step: "send") { Self.message(page: self.page, notes: sent, file: $0) } }
        current { [weak self] draft in
            guard let self else { return }
            if draft == "" { return self.show("Show one draft to reshoot it") }
            self.label(of: draft) { [weak self] label in
                guard let self else { return }
                self.hand([], tag: "sent", step: "send", showing: label ?? draft) { _ in
                    Self.message(page: self.page, notes: [], file: nil, showing: draft)
                }
            }
        }
    }

    /// Asks the page's agent for small edits in place, the way the owner would type them. The notes go with
    /// it, kept in a file of their own, and the page starts clean.
    func tweak() {
        let sent = notes.filter(\.valid)
        guard !sent.isEmpty else { return }
        hand(sent, tag: "tweaked", step: "tweak") { _ in Self.tweakMessage(page: self.page, notes: sent) + self.made.goodLine }
    }

    /// Hands `sent` to the page's agent; it waits its turn behind what's already asked.
    private func hand(_ sent: [Note], tag: String, step: String, showing: String? = nil, message: (URL?) -> String) {
        let changes = sent.isEmpty ? [WexPageAgent.Change(text: "A fresh take", draft: showing)]
            : sent.map { WexPageAgent.Change(text: $0.text, draft: $0.draftName ?? $0.draft, keep: $0.keep) }
        var kept: URL?
        if !sent.isEmpty {
            let file = Self.file(for: page), aside = spare(file, tag)
            if (try? FileManager.default.moveItem(at: file, to: aside)) != nil { kept = aside }
        }
        let text = message(kept)
        let hash = Self.fileHash(page)
        guard send(text, changes, kept) else {
            if let kept { try? FileManager.default.moveItem(at: kept, to: Self.file(for: page)) }
            return show(WexPageAgent.canLock(page) ? "The page's agent couldn't start"
                        : "Move this page into a folder of its own first: its agent can only touch that folder", sticky: true)
        }
        let sendIn = SendIn(file: kept?.path, count: sent.count, pageHash: hash)
        let sendOut = SendOut(terminal: "page agent", message: text)
        if sent.isEmpty { recordTrace(note: nil, step: step, input: sendIn, output: sendOut) }
        for note in sent { recordTrace(note: note.id, step: step, input: sendIn, output: sendOut) }
        notes = []
        marking = false
        draft = nil
        redraw()
    }

    /// The template the page was built with: a row of draft cards is the Web design trial's.
    private static func readme(for page: URL) -> String {
        let trial = BoundedFile.read(page, limit: 16 * 1024 * 1024)?.range(of: Data(#"id="draftStrip""#.utf8)) != nil
        return "~/.claude/skills/artifact-templates/templates/\(trial ? "web-design" : "ui-design")/README.md"
    }

    static func tweakMessage(page: URL, notes: [Note]) -> String {
        let readme = readme(for: page)
        let marks = notes.filter(\.valid).map { note in
            var whereAt: [String] = []
            if let id = note.draft { whereAt.append("into draft \"\(note.draftName ?? id)\"") }
            if let from = note.from { whereAt.append("brought over from draft \"\(from)\"") }
            if let place = note.place, !place.isEmpty { whereAt.append("on \"\(place)\"") }
            if let path = note.path, !path.isEmpty {
                whereAt.append("element \"\(path)\"")
            } else if let raw = note.snippet, !raw.isEmpty {
                let clean = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "`", with: "'")
                whereAt.append("html `\(clean)`")
            } else if let seen = note.seen, !seen.isEmpty {
                whereAt.append("showing \"\(seen.split(whereSeparator: \.isWhitespace).prefix(12).joined(separator: " "))\"")
            }
            let words = note.text.replacingOccurrences(of: "\n", with: " ")
            let said = note.keep ? "keep: \(words)" : words
            return whereAt.isEmpty ? said : "\(said), \(whereAt.joined(separator: ", "))"
        }
        return "Tweak the UI design \(page.path) (its template: \(readme), \"Tweak\"): " + marks.joined(separator: "; ") + "."
    }

    private func show(_ text: String, sticky: Bool = false) {
        said = text
        saidSticky = sticky
        building = nil
        guard !sticky else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated { if self?.said == text && self?.saidSticky == false { self?.said = nil } }
        }
    }

    /// One line, as it's typed into the terminal.
    static func message(page: URL, notes: [Note], file: URL?, showing: String? = nil) -> String {
        let readme = readme(for: page)
        let head = "Reshoot the UI design \(page.path) (its template: \(readme), \"Reshoot\")."
        let made = made(for: page)
        guard !notes.isEmpty, let file else {
            return head + made.goodLine + " No notes: the same brief, a completely fresh take"
                + (showing.map { " of the draft with id \($0)." } ?? ".")
        }
        let trace = traceFile(for: page).path
        var madeLine = ""
        if !made.copies.isEmpty || !made.names.isEmpty {
            let copies = made.copies.map { "\"\($0.label)\" (id \($0.id)) is a new alternative, a copy of id \($0.of) with its rounds" }
            let names = made.names.sorted { $0.key < $1.key }.map { "id \($0.key) is now called \"\($0.value)\"" }
            madeLine = " Drafts the owner made on the page (add them to spec.json): " + (copies + names).joined(separator: "; ") + "."
        }
        let marks = notes.filter(\.valid).enumerated().map { index, note in
            let words = note.seen.map { $0.split(whereSeparator: \.isWhitespace).prefix(24).joined(separator: " ") }
            let pathPart = note.path.flatMap { $0.isEmpty ? nil : ", element \"\($0)\"" } ?? ""
            let htmlPart = note.snippet.flatMap { raw -> String? in
                let clean = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "`", with: "'")
                return clean.isEmpty ? nil : ", html `\(clean)`"
            } ?? ""
            let into = note.draft.map { id in ", into draft \"\(note.draftName ?? id)\" (id \(id))" } ?? ""
            let over = note.from.map { ", brought over from draft \"\($0)\"" } ?? ""
            let showing = into + over + (note.place.map { ", on \"\($0)\"" } ?? "")
                + pathPart + htmlPart
                + (words.flatMap { $0.isEmpty ? nil : ", showing \"\($0)\"" } ?? "")
            return "\(note.keep ? "keep" : "update") #\(index + 1) (id \(note.id.uuidString), box at \(Int(note.x)),\(Int(note.y)), "
                + "\(Int(note.w))×\(Int(note.h)) px\(showing)): \(note.text.replacingOccurrences(of: "\n", with: " "))"
        }
        let receipt = " Before redrawing, append one JSON line per mark to \(trace): "
            + "{\"step\":\"understand\",\"who\":\"agent\",\"note\":\"<id>\",\"out\":\"which element in your HTML you took the mark to be, and what you will do\"}."
            + " Once you write the new round, append one more line per mark: "
            + "{\"step\":\"redraw\",\"who\":\"agent\",\"note\":\"<id>\",\"out\":\"the new file\"}."
        return head + madeLine + made.goodLine + " The owner's notes (also in \(file.path); trace in \(trace)): " + marks.joined(separator: "; ")
            + ". Keep what's marked keep, update what's marked update, each in the draft it goes into (a new round there),"
            + " and leave the rest as it is." + receipt
    }

    /// The script that draws the notes on the page: a numbered box each, green to keep, amber to change.
    var script: String {
        let json = (try? JSONEncoder().encode(notes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return Self.under + Self.samePlace + """
            (function(n){var o=document.getElementById('__wexMarks');if(o)o.remove();
            if(window.__wexMarksTick){clearInterval(window.__wexMarksTick);window.__wexMarksTick=null}
            (window.__wexMarksStop||[]).forEach(function(f){f()});window.__wexMarksStop=[];if(!n.length)return;
            var c=document.createElement('div');c.id='__wexMarks';
            c.style.cssText='position:absolute;left:0;top:0;width:0;height:0;z-index:2147483647;pointer-events:none';
            var spot=function(m){var s=[].slice.call(document.querySelectorAll('.slot[data-alt]'));
            var e=s.filter(function(x){return x.getAttribute('data-alt')===m.draft})[0]||s[0],f=m.at&&m.at[2]>0&&e&&e.querySelector('iframe');
            if(!f)return m;var r=f.getBoundingClientRect();if(!r.width)return m;var k=r.width/m.at[2];
            return {x:r.left+scrollX+(m.x-m.at[0])*k,y:r.top+scrollY+(m.y-m.at[1])*k,w:m.w*k,h:m.h*k}};
            var put=function(b,p){b.style.left=p.x+'px';b.style.top=p.y+'px';b.style.width=p.w+'px';b.style.height=p.h+'px'};
            n.forEach(function(m,i){var col=m.keep?'#3FB27F':'#E0A93B';var b=document.createElement('div');
            b.style.cssText='position:absolute;box-sizing:border-box;border-radius:6px;border:2px solid '+col+';background:'+col+'1f';put(b,spot(m));
            var t=document.createElement('div');t.textContent=i+1;
            t.style.cssText='position:absolute;left:-10px;top:-10px;width:20px;height:20px;border-radius:10px;display:grid;place-items:center;font:600 11px -apple-system,sans-serif;color:#111;background:'+col;
            b.appendChild(t);if(m.from){var f=document.createElement('div');f.textContent='from '+m.from;
            f.style.cssText='position:absolute;right:4px;top:-19px;padding:1px 7px;border-radius:999px;font:500 10px -apple-system,sans-serif;color:#C9BEFF;background:#17151B;border:1px solid rgba(110,86,207,.5);white-space:nowrap';
            b.appendChild(f)}c.appendChild(b)});document.body.appendChild(c);
            var words=function(t){return (t||'').toLowerCase().split(/[^a-z0-9]+/).filter(function(x){return x.length>2})};
            var share=function(a,b,part){var s=words(a);if(!s.length)return true;var now=words(b);
            return s.filter(function(x){return now.indexOf(x)>=0}).length>=s.length*part};
            var same=function(a,b){return share(a,b,0.5)};
            var check=function(){var cur=window.__wexCurrentDraft?window.__wexCurrentDraft():undefined;
            [].forEach.call(c.children,function(b,i){var m=n[i],p=spot(m);put(b,p);
            if(m.draft!=null&&cur!==undefined&&cur!==m.draft&&!(cur===null&&[].some.call(document.querySelectorAll('.slot[data-alt]'),
            function(s){return s.getAttribute('data-alt')===m.draft}))){b.style.display='none';return}
            if(m.from!=null){b.style.display='';return}if(m.seen==null)return;
            var x=p.x-scrollX,y=p.y-scrollY,here=m.place==null||window.__wexSamePlace(m.place,window.__wexWhere(x,y,p.w,p.h));
            b.style.display=here&&same(m.seen,window.__wexUnder(x,y,p.w,p.h))?'':'none'})};
            var q=false,docs=[];var soon=function(){if(q)return;q=true;setTimeout(function(){q=false;check()},30)};
            var watch=function(d){if(docs.indexOf(d)>=0)return;docs.push(d);
            var o=new MutationObserver(function(rs){if(rs.some(function(r){return !c.contains(r.target)}))soon()});
            o.observe(d.documentElement,{subtree:true,childList:true,attributes:true,characterData:true});
            var evs=['click','keyup','scroll','transitionend','animationend'];evs.forEach(function(e){d.addEventListener(e,soon,true)});
            window.__wexMarksStop.push(function(){o.disconnect();evs.forEach(function(e){d.removeEventListener(e,soon,true)})})};
            var frames=function(d){[].forEach.call(d.querySelectorAll('iframe'),function(f){try{var x=f.contentDocument;
            if(x&&x.documentElement){watch(x);frames(x)}}catch(e){}})};
            // While the page moves the design (the draft row folding), the boxes move with it.
            var until=0,follow=function(){if(!c.isConnected)return;[].forEach.call(c.children,function(b,i){put(b,spot(n[i]))});
            if(performance.now()<until)requestAnimationFrame(follow)};
            var moved=function(){var idle=performance.now()>=until;until=performance.now()+400;if(idle)requestAnimationFrame(follow)};
            document.addEventListener('transitionrun',moved,true);addEventListener('resize',moved);
            window.__wexMarksStop.push(function(){document.removeEventListener('transitionrun',moved,true);removeEventListener('resize',moved)});
            var tick=function(){frames(document);check()};
            watch(document);tick();window.__wexMarksTick=setInterval(tick,400)})(\(json));
            """
    }
}

/// The UI design page's one message to Wex: the drafts it made, as JSON, from its main frame only.
@MainActor
private final class WexDraftsHandler: NSObject, WKScriptMessageHandler {
    static let name = "wexDrafts"
    static let goodName = "wexGood"
    private let limit: Int
    private let save: (Data) -> Void

    init(limit: Int, save: @escaping (Data) -> Void) {
        self.limit = limit
        self.save = save
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let text = message.body as? String, text.utf8.count <= limit else { return }
        save(Data(text.utf8))
    }
}

/// Over the page while marking: a tap goes to the page, a drag draws a box, and letting go asks for its note.
final class WexMarkLayer: NSView {
    private struct ReadPayload: Decodable {
        struct Info: Decodable {
            var tag: String
            var classes: [String]
            var path: String
            var html: String?
            var rect: [Double]
            var seen: String
        }
        var scrollX: Double
        var scrollY: Double
        var innerWidth: Double
        var info: Info?
        /// The frame of the design under the box: see `Note.at`.
        var at: [Double]?
        /// The draft of the pane under the box.
        var slot: String?
        var place: String
        var drafts: [WexDesignNotes.Draft]?
    }

    /// Marking's pointer: a crosshair with a small dashed box, so a click is plainly still a click.
    static let cursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { _ in
            let arms = NSBezierPath()
            for (from, to) in [((9.0, 1.0), (9.0, 7.0)), ((9.0, 11.0), (9.0, 17.0)), ((1.0, 9.0), (7.0, 9.0)), ((11.0, 9.0), (17.0, 9.0))] {
                arms.move(to: NSPoint(x: from.0, y: from.1))
                arms.line(to: NSPoint(x: to.0, y: to.1))
            }
            arms.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.55).setStroke()
            arms.lineWidth = 3.2
            arms.stroke()
            NSColor.white.setStroke()
            arms.lineWidth = 1.6
            arms.stroke()
            let box = NSBezierPath(roundedRect: NSRect(x: 16.5, y: 16.5, width: 13, height: 11), xRadius: 2.5, yRadius: 2.5)
            NSColor(losttyHex: 0x64A5F6).withAlphaComponent(0.25).setFill()
            box.fill()
            NSColor(losttyHex: 0x64A5F6).setStroke()
            box.lineWidth = 1.5
            box.setLineDash([3, 2], count: 2, phase: 0)
            box.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }()

    weak var web: WKWebView? { didSet { wireWeb() } }
    var notes: WexDesignNotes? { didSet { wireWeb() } }
    private var start: NSPoint?
    /// The press, held until it's plainly a drag; a tap hands it to the page.
    private var down: NSEvent?
    private var dragging = false
    private var box: NSRect? { didSet { needsDisplay = true } }
    private var picked: NSRect? { didSet { needsDisplay = true } }
    private var pickTask: DispatchWorkItem?
    private var lastPick: CFAbsoluteTime = 0
    private var pickToken = 0

    /// The design bar over the layer, in its coordinates: the pointer stays an arrow there.
    var bar: NSRect = .zero {
        didSet { if bar != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func wireWeb() {
        guard let notes else { return }
        notes.viewWidth = { [weak web] in Double(web?.bounds.width ?? 0) }
        notes.evaluate = { [weak web] js, done in
            guard let web else { return done(nil) }
            web.evaluateJavaScript(js) { value, _ in
                MainActor.assumeIsolated { done(value) }
            }
        }
        notes.snapshot = { [weak web] rect, done in
            guard let web else { return done(nil) }
            let clipped = rect.intersection(web.bounds)
            guard clipped.width > 0, clipped.height > 0 else { return done(nil) }
            let config = WKSnapshotConfiguration()
            config.rect = clipped
            web.takeSnapshot(with: config) { image, _ in
                guard let tiff = image?.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    done(nil)
                    return
                }
                done(png)
            }
        }
    }

    /// Marking's pointer while a box can be dragged: not while its note is being written, nor over the bar.
    override func resetCursorRects() {
        guard notes?.draft == nil else { return }
        let cut = bar.intersection(bounds)
        guard !cut.isEmpty else { return addCursorRect(bounds, cursor: Self.cursor) }
        for rect in [NSRect(x: 0, y: 0, width: bounds.width, height: cut.minY),
                     NSRect(x: 0, y: cut.maxY, width: bounds.width, height: bounds.height - cut.maxY),
                     NSRect(x: 0, y: cut.minY, width: cut.minX, height: cut.height),
                     NSRect(x: cut.maxX, y: cut.minY, width: bounds.width - cut.maxX, height: cut.height)]
        where rect.width > 0 && rect.height > 0 {
            addCursorRect(rect, cursor: Self.cursor)
        }
    }

    override func mouseDown(with event: NSEvent) {
        pickTask?.cancel()
        pickTask = nil
        pickToken += 1
        start = convert(event.locationInWindow, from: nil)
        down = event
        dragging = false
        box = nil
        picked = nil
    }

    /// The page scrolls under the layer as it would without it.
    override func scrollWheel(with event: NSEvent) {
        if let web { web.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    /// WebKit takes a pointer move only where its view is on top, so the page under the layer gets
    /// its moves from here, with the layer out of the way of WebKit's check, and its hover effects
    /// run. Not under the bar, nor while a note is written.
    override func mouseMoved(with event: NSEvent) {
        guard let web else { return super.mouseMoved(with: event) }
        if marks(event) {
            Self.holder = self
            passingThrough { web.pointer(#selector(NSResponder.mouseMoved(with:)), event) }
        } else if Self.holder === self {
            Self.holder = nil
            web.pointer(#selector(NSResponder.mouseExited(with:)), event)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard let web else { return super.mouseEntered(with: event) }
        guard marks(event) else { return }
        Self.holder = self
        passingThrough { web.pointer(#selector(NSResponder.mouseEntered(with:)), event) }
    }

    override func mouseExited(with event: NSEvent) {
        guard let web else { return super.mouseExited(with: event) }
        if Self.holder === self { Self.holder = nil }
        web.pointer(#selector(NSResponder.mouseExited(with:)), event)
    }

    /// The layer is out of hit tests while `body` runs, so WebKit finds its page on top.
    private var passing = false

    private func passingThrough(_ body: () -> Void) {
        passing = true
        body()
        passing = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? { passing ? nil : super.hitTest(point) }

    private func marks(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        return notes?.draft == nil && bounds.contains(point) && !bar.contains(point)
    }

    /// The layer whose crosshair holds while the page under it is hovered: WebKit sets the page's
    /// own cursor as it takes each move, and that would replace the crosshair.
    private static weak var holder: WexMarkLayer? { didSet { if holder != nil { holdCrosshair() } } }

    /// Whether the crosshair holds now: its layer still shows, in the key window, with the pointer on it.
    private static var holding: Bool {
        guard let holder, let window = holder.window, window.isKeyWindow,
              !holder.isHiddenOrHasHiddenAncestor, holder.notes?.draft == nil else { return false }
        let point = holder.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return holder.bounds.contains(point) && !holder.bar.contains(point)
    }

    private static var holdsCrosshair = false

    private static func holdCrosshair() {
        guard !holdsCrosshair, let method = class_getInstanceMethod(NSCursor.self, #selector(NSCursor.set)) else { return }
        holdsCrosshair = true
        typealias Set = @convention(c) (NSCursor, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Set.self)
        let set: @convention(block) (NSCursor) -> Void = { cursor in
            let held = Thread.isMainThread && MainActor.assumeIsolated { holding }
            original(held ? WexMarkLayer.cursor : cursor, #selector(NSCursor.set))
        }
        method_setImplementation(method, imp_implementationWithBlock(set))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let now = convert(event.locationInWindow, from: nil)
        if !dragging {
            guard hypot(now.x - start.x, now.y - start.y) >= 4 else { return }
            dragging = true
        }
        let current = NSRect(x: min(start.x, now.x), y: min(start.y, now.y), width: abs(now.x - start.x), height: abs(now.y - start.y))
        box = current
        guard current.width > 8, current.height > 8 else {
            pickTask?.cancel()
            pickTask = nil
            picked = nil
            return
        }
        schedulePick(for: current)
    }

    private func schedulePick(for rect: NSRect) {
        let elapsed = CFAbsoluteTimeGetCurrent() - lastPick
        pickTask?.cancel()
        if elapsed >= 0.08 {
            pickTask = nil
            probePick(for: rect)
        } else {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let box = self.box, box.width > 8, box.height > 8 else { return }
                    self.pickTask = nil
                    self.probePick(for: box)
                }
            }
            pickTask = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.08 - elapsed), execute: work)
        }
    }

    private func probePick(for rect: NSRect) {
        guard let web, web.bounds.width > 0 else { return }
        lastPick = CFAbsoluteTimeGetCurrent()
        let view = web.bounds.width
        let token = pickToken
        let js = "if(!window.__wexPickRect){" + WexDesignNotes.under + "}" + """
            (function(){var s=innerWidth/\(view);
            var r=window.__wexPickRect(\(rect.minX)*s,\(rect.minY)*s,\(rect.width)*s,\(rect.height)*s);
            return r?[innerWidth,r[0],r[1],r[2],r[3]]:null})()
            """
        web.evaluateJavaScript(js) { [weak self] value, _ in
            MainActor.assumeIsolated {
                guard let self, self.pickToken == token, self.box != nil else { return }
                guard let nums = value as? [Double], nums.count == 5, nums[0] > 0 else {
                    self.picked = nil
                    return
                }
                let scale = view / nums[0]
                let outline = NSRect(x: nums[1] * scale, y: nums[2] * scale, width: nums[3] * scale, height: nums[4] * scale)
                let finite = [outline.minX, outline.minY, outline.width, outline.height].allSatisfy(\.isFinite)
                self.picked = finite && outline.width > 0 && outline.height > 0 ? outline : nil
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        pickTask?.cancel()
        pickTask = nil
        pickToken += 1
        let token = pickToken
        // A tap, not a drag: the page gets the click (or the double-click) as if the layer weren't there.
        if !dragging, let pressed = down, let web, notes?.draft == nil {
            down = nil
            box = nil
            picked = nil
            web.mouseDown(with: pressed)
            web.mouseUp(with: event)
            return
        }
        down = nil
        dragging = false
        guard let box, box.width > 8, box.height > 8, let web, web.bounds.width > 0 else {
            self.box = nil
            self.picked = nil
            return
        }
        let view = web.bounds.width
        let js = WexDesignNotes.under + """
            (function(){var s=innerWidth/\(view),a=[\(box.minX)*s,\(box.minY)*s,\(box.width)*s,\(box.height)*s];
            return JSON.stringify({scrollX:scrollX,scrollY:scrollY,innerWidth:innerWidth,
            info:window.__wexPickInfo.apply(null,a),place:window.__wexWhere.apply(null,a),
            slot:(function(e){e=e&&e.closest('.slot[data-alt]');return e?e.getAttribute('data-alt'):null})
            (document.elementFromPoint(a[0]+a[2]/2,a[1]+a[3]/2)),
            at:(function(e){if(!e||e.tagName!=='IFRAME'||!e.closest('.slot[data-alt]'))return null;var r=e.getBoundingClientRect();
            return [r.left+scrollX,r.top+scrollY,r.width]})(document.elementFromPoint(a[0]+a[2]/2,a[1]+a[3]/2)),
            drafts:window.__wexDraftList?window.__wexDraftList():[]})})()
            """
        web.evaluateJavaScript(js) { [weak self] value, _ in
            MainActor.assumeIsolated {
                guard let self, self.pickToken == token,
                      let json = value as? String, let data = json.data(using: .utf8),
                      let read = try? JSONDecoder().decode(ReadPayload.self, from: data),
                      read.innerWidth > 0 else { return }
                let scale = view / read.innerWidth
                let viewportBox = WexDesignNotes.Rect(x: box.minX / scale, y: box.minY / scale,
                                                      w: box.width / scale, h: box.height / scale)
                let pageBox = WexDesignNotes.Rect(x: viewportBox.x + read.scrollX, y: viewportBox.y + read.scrollY,
                                                  w: viewportBox.w, h: viewportBox.h)
                var elementRect: WexDesignNotes.Rect?
                var elementViewRect: NSRect?
                if let r = read.info?.rect, r.count == 4, r.allSatisfy(\.isFinite), r[2] > 0, r[3] > 0 {
                    elementRect = WexDesignNotes.Rect(x: r[0], y: r[1], w: r[2], h: r[3])
                    let viewRect = NSRect(x: r[0] * scale, y: r[1] * scale, width: r[2] * scale, height: r[3] * scale)
                    elementViewRect = viewRect
                    self.picked = viewRect
                } else {
                    self.picked = nil
                }
                let seen = read.info?.seen ?? ""
                let place = read.place.isEmpty ? nil : read.place
                let path = read.info?.path ?? ""
                let snippet = WexDesignNotes.snippet(from: read.info?.html ?? "")
                let drafts = read.drafts ?? []
                // Comparing, no draft is the current one: the pane under the box says which.
                let here = drafts.first(where: \.current) ?? drafts.first { $0.id == read.slot }
                self.notes?.drafts = drafts
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                let draft = WexDesignNotes.Note(x: pageBox.x, y: pageBox.y, w: pageBox.w, h: pageBox.h, at: read.at,
                                                text: "", keep: false, seen: seen, place: place,
                                                path: path.isEmpty ? nil : path,
                                                snippet: snippet.isEmpty ? nil : snippet,
                                                draft: here?.id, draftName: here?.label)
                guard draft.valid else { return }
                let viewBox = WexDesignNotes.Rect(x: box.minX, y: box.minY, w: box.width, h: box.height)
                self.notes?.pendingPick = WexDesignNotes.Pick(
                    noteID: draft.id, viewBox: viewBox, pageBox: pageBox, viewportBox: viewportBox,
                    zoom: scale, scrollX: read.scrollX, scrollY: read.scrollY,
                    tag: read.info?.tag ?? "", classes: read.info?.classes ?? [], path: path, snippet: snippet,
                    elementRect: elementRect, elementViewRect: elementViewRect, seen: seen, place: place
                )
                self.notes?.draft = draft
            }
        }
    }

    /// The box just dragged stays drawn until its note is saved or dropped.
    func clear() {
        pickTask?.cancel()
        pickTask = nil
        pickToken += 1
        box = nil
        picked = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.12).setFill()
        bounds.fill()
        if let picked {
            let outline = NSBezierPath(roundedRect: picked, xRadius: 4, yRadius: 4)
            NSColor(losttyHex: 0x64A5F6).withAlphaComponent(0.08).setFill()
            outline.fill()
            NSColor(losttyHex: 0x64A5F6).setStroke()
            outline.lineWidth = 1.5
            outline.stroke()
        }
        guard let box else { return }
        let path = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        NSColor(losttyHex: 0xE0A93B).withAlphaComponent(0.14).setFill()
        path.fill()
        NSColor(losttyHex: 0xE0A93B).setStroke()
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        path.stroke()
    }
}

/// A UI design page's buttons, at its bottom right: Mark, to drag a box over a part and note what to keep
/// or change; Reshoot, for another take with those notes; and Tweak, for small edits in place. Marking,
/// it turns into the note.
struct WexDesignBar: View {
    @ObservedObject var notes: WexDesignNotes
    @State private var text = ""
    @State private var keep = false
    /// The draft the note applies to, when it isn't the one it's drawn on.
    @State private var into: String?
    @State private var listing = false
    @State private var peekEnd: Task<Void, Never>?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if notes.draft != nil { editor.transition(.opacity.combined(with: .move(edge: .bottom))) }
            HStack(alignment: .bottom, spacing: 8) {
                if notes.peeking, notes.working { queue.transition(.opacity) }
                if notes.approved {
                    WexApproval(undoing: $notes.undoing) { notes.unapprove() }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                WexApproveButton(approved: notes.approved) { notes.approved ? notes.build() : notes.approve() }
                    .disabled(notes.approved && !notes.canBuild)
            }
            HStack(spacing: 8) {
                if notes.working {
                    WexProgressIcon(changes: notes.asks.reduce(0) { $0 + $1.changes.count })
                        .onHover(perform: peek)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                HStack(spacing: 6) {
                    if let said = notes.said {
                        Button {
                            notes.dismissSaid()
                        } label: {
                            Text(said).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
                                .padding(.horizontal, 8).frame(height: 26).contentShape(Capsule())
                        }
                        .buttonStyle(WexDesignPress())
                        .backport.pointerStyle(.link)
                        .help("Click to dismiss")
                        .transition(.opacity)
                        if notes.building != nil {
                            WexDesignButton(symbol: "stop.fill", title: "Cancel build",
                                            help: "Tell the terminal to stop building this") { notes.cancelBuild() }
                                .transition(.opacity)
                        }
                    }
                    if !notes.notes.isEmpty {
                        WexDesignButton(symbol: "list.bullet", title: "\(notes.notes.count)", help: "The notes on this design") {
                            listing.toggle()
                        }
                        .popover(isPresented: $listing, arrowEdge: .top) { list }
                    }
                    if notes.working {
                        WexDesignButton(symbol: "eye", title: "Watch", help: "See the page's agent at work, in a terminal") {
                            notes.watch()
                        }
                        .transition(.opacity)
                    }
                    WexDesignButton(symbol: "rectangle.dashed", title: notes.marking ? "Done" : "Mark", on: notes.marking,
                                    help: "Drag a box over a part of the design and note what to keep or change") {
                        notes.marking.toggle()
                        if !notes.marking { notes.draft = nil }
                    }
                    WexDesignButton(symbol: "arrow.triangle.2.circlepath",
                                    title: notes.notes.isEmpty ? "Reshoot" : "Reshoot with \(notes.notes.count)",
                                    help: notes.notes.isEmpty ? "Ask for a fresh take on the same brief"
                                        : "Ask for another take that keeps and changes what the notes say") {
                        notes.reshoot()
                    }
                    WexDesignButton(symbol: "slider.horizontal.3", title: "Tweak",
                                    help: notes.notes.isEmpty ? "Mark a part first, then ask for a small edit in place"
                                        : "Ask for small edits to this round, in place, as the notes say") {
                        notes.tweak()
                    }
                    .disabled(notes.notes.isEmpty)
                }
                .padding(5)
                .background(Capsule().fill(Color(losttyHex: 0x17151B).opacity(0.96)))
                .overlay(Capsule().strokeBorder(WexTheme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            }
        }
        .onChange(of: notes.working) { if !$0 { notes.peeking = false } }
        .animation(.easeOut(duration: 0.16), value: notes.peeking)
        .animation(.easeOut(duration: 0.14), value: notes.undoing)
        .animation(.easeOut(duration: 0.16), value: notes.draft)
        .animation(.easeOut(duration: 0.16), value: notes.said)
        .animation(.easeOut(duration: 0.18), value: notes.approved)
        .animation(.easeOut(duration: 0.16), value: notes.working)
        .padding(14)
    }

    /// Open while the pointer is on the icon or the list, with a moment to cross between them.
    private func peek(_ inside: Bool) {
        peekEnd?.cancel()
        if inside {
            if !notes.peeking { notes.peeking = true }
            return
        }
        peekEnd = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if !Task.isCancelled { notes.peeking = false }
        }
    }

    /// What's being changed now, and what waits.
    private var queue: some View {
        let rows = VStack(alignment: .leading, spacing: 8) {
            if let first = notes.asks.first {
                heading("CHANGING NOW")
                changes(first.changes, now: true)
            }
            if notes.asks.count > 1 {
                heading("QUEUED").padding(.top, 4)
                changes(notes.asks.dropFirst().flatMap(\.changes), now: false)
            }
        }
        .padding(12)
        .frame(width: 300, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(maxHeight: 280)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(losttyHex: 0x17151B).opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(WexTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .onHover(perform: peek)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(WexTheme.textSecondary.opacity(0.8))
    }

    private func changes(_ list: [WexPageAgent.Change], now: Bool) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { _, change in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(now ? Color(losttyHex: 0xE0A93B) : .clear)
                    .overlay(Circle().strokeBorder(now ? .clear : WexTheme.textSecondary, lineWidth: 1))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(change.keep ? "Keep: \(change.text)" : change.text).font(.system(size: 12)).lineLimit(3)
                        .foregroundStyle(now ? WexTheme.textPrimary : WexTheme.textSecondary)
                    if let draft = change.draft {
                        Text(draft).font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
                    }
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Note \(notes.notes.count + 1)").font(.system(size: 11, weight: .semibold)).foregroundStyle(WexTheme.textSecondary)
            TextField("What to keep or change here", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 12.5)).lineLimit(2...5)
                .padding(8).background(RoundedRectangle(cornerRadius: 7).fill(Color(losttyHex: 0x0E0C11)))
                .focused($typing)
                .onSubmit(save)
                .backport.onKeyPress(.return) { _ in save(); return .handled }
            HStack(spacing: 6) {
                WexDesignChoice(title: "Keep", color: Color(losttyHex: 0x3FB27F), on: keep) { keep = true }
                WexDesignChoice(title: "Update", color: Color(losttyHex: 0xE0A93B), on: !keep) { keep = false }
            }
            if !notes.drafts.isEmpty { applyTo }
            if isSettled {
                Text("You marked this state as looking good, so an update won't show. Pick another draft, or untick it first.")
                    .font(.system(size: 11)).foregroundStyle(Color(losttyHex: 0x3FB27F)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Spacer()
                WexDesignButton(symbol: "xmark", title: "", help: "Drop this box") { close() }
                WexDesignButton(symbol: "checkmark", title: "Save", on: true, help: "Save the note (Return)") { save() }
                    .disabled(isSettled)
            }
        }
        .padding(12)
        .frame(width: 320)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(losttyHex: 0x17151B).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(WexTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { typing = true } }
        .onExitCommand(perform: close)
    }

    /// Apply to: the page's drafts, the one it's drawn on first chosen, and + to copy that one into a new draft.
    private var applyTo: some View {
        let here = notes.draft?.draft
        let target = into ?? here
        return VStack(alignment: .leading, spacing: 5) {
            Text("APPLY TO").font(.system(size: 10, weight: .semibold)).foregroundStyle(WexTheme.textSecondary.opacity(0.8))
            WexFlow(spacing: 5) {
                ForEach(notes.drafts) { draft in
                    WexDesignChoice(title: draft.label + (draft.id == here ? " (here)" : ""), color: Color(losttyHex: 0x8B7AF0),
                                    on: draft.id == target) { into = draft.id == here ? nil : draft.id }
                }
                WexDesignButton(symbol: "plus", title: "", help: "Copy this draft into a new one, and apply the note there") {
                    notes.copyDraft { made in if let made { into = made.id } }
                }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(notes.notes.enumerated()), id: \.element.id) { index, note in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(index + 1)").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(note.keep ? Color(losttyHex: 0x3FB27F) : Color(losttyHex: 0xE0A93B)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text((note.keep ? "Keep" : "Update") + (note.draftName.map { " · \($0)" } ?? ""))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(WexTheme.textSecondary)
                        Text(note.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    WexDesignButton(symbol: "trash", title: "", help: "Remove this note") { notes.remove(note) }
                }
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    /// The draft it goes into shows this state as the owner approved it: a change wouldn't show there.
    private var isSettled: Bool {
        let target = into ?? notes.draft?.draft
        return !keep && notes.drafts.first { $0.id == target }?.good == true
    }

    private func save() {
        guard var note = notes.draft, !isSettled else { return }
        // Keep or Change alone is a note too.
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        note.keep = keep
        if let into, into != note.draft, let target = notes.drafts.first(where: { $0.id == into }) {
            let from = note.draftName ?? note.draft ?? "the other draft"
            note.from = from
            note.draft = target.id
            note.draftName = target.label
            note.text = WexDesignNotes.warped(words, keep: keep, from: from)
            notes.save(note)
            notes.warp(note)
        } else {
            note.text = words.isEmpty ? (keep ? "Keep this exactly as it is" : "Rework this part, your call how") : words
            notes.save(note)
        }
        into = nil
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        text = ""
        keep = false
    }

    private func close() {
        notes.draft = nil
        text = ""
        into = nil
    }
}

/// A button in the design bar: a soft tile under the pointer, pressed in, the pointing hand, a tap.
struct WexDesignButton: View {
    let symbol: String
    let title: String
    var on = false
    let help: String
    let action: () -> Void
    @State private var inside = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                if !title.isEmpty { Text(title).font(.system(size: 12, weight: .medium)) }
            }
            .foregroundStyle(on ? Color.black : inside && enabled ? WexTheme.textPrimary : WexTheme.textSecondary)
            .padding(.horizontal, title.isEmpty ? 7 : 10)
            .frame(height: 26)
            .background(Capsule().fill(on ? Color(losttyHex: 0xE0A93B) : inside && enabled ? Color.white.opacity(0.09) : .clear))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(WexDesignPress())
        .onHover { inside = $0 }
        .backport.pointerStyle(enabled ? .link : nil)
        .help(help)
        .accessibilityLabel(title.isEmpty ? help : title)
        .animation(.easeOut(duration: 0.12), value: inside)
        .animation(.easeOut(duration: 0.12), value: on)
        .animation(.easeOut(duration: 0.16), value: enabled)
    }
}

/// Left of the action row while the page's agent works: a spinner. Hovered, the bar lists the changes.
private struct WexProgressIcon: View {
    let changes: Int
    @State private var inside = false

    var body: some View {
        ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color(losttyHex: 0x17151B).opacity(0.96)))
            .overlay(Circle().fill(Color.white.opacity(inside ? 0.09 : 0)))
            .overlay(Circle().strokeBorder(WexTheme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .contentShape(Circle())
            .onHover { inside = $0 }
            .animation(.easeOut(duration: 0.12), value: inside)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(changes == 1 ? "1 change in progress" : "\(changes) changes in progress")
    }
}

/// Everyone's picture until Wex has users, giving the thumbs up. Hovered, the thumb turns into an x: a click takes
/// the approval back.
private struct WexApproval: View {
    @Binding var undoing: Bool
    let undo: () -> Void
    @State private var thumb = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            undo()
        } label: {
            HStack(spacing: 8) {
                if undoing {
                    Text("Undo approval").font(.system(size: 12, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
                        .fixedSize()
                        .padding(.horizontal, 11).frame(height: 26)
                        .background(Capsule().fill(Color(losttyHex: 0x17151B).opacity(0.96)))
                        .overlay(Capsule().strokeBorder(WexTheme.hairline, lineWidth: 1))
                        .transition(.opacity)
                }
                picture
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WexDesignPress())
        .onHover { inside in
            if inside { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            undoing = inside
        }
        .backport.pointerStyle(.link)
        .help("Approved. Click to take it back")
        .accessibilityLabel("Approved. Undo approval")
        .animation(.easeOut(duration: 0.14), value: undoing)
        .onAppear {
            withAnimation(still ? nil : .spring(response: 0.38, dampingFraction: 0.5).delay(0.12)) { thumb = true }
        }
    }

    private var picture: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color(losttyHex: 0xEFEAF3), Color(losttyHex: 0x5B5566))
            .frame(width: 34, height: 34)
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
            .overlay(alignment: .bottomLeading) {
                Image(systemName: undoing ? "xmark" : "hand.thumbsup.fill")
                    .font(.system(size: undoing ? 8 : 9, weight: .bold))
                    .foregroundStyle(undoing ? Color.white : Color.black)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color(losttyHex: undoing ? 0x6B6476 : 0x3FB27F)))
                    .overlay(Circle().strokeBorder(Color(losttyHex: 0x17151B), lineWidth: 1.5))
                    .rotationEffect(.degrees(thumb ? 0 : 50), anchor: .bottomLeading)
                    .scaleEffect(thumb ? 1 : 0.2)
                    .offset(x: -6, y: 4)
            }
            .padding(.leading, 6)
    }
}

/// Approve, then Build once the design is approved. Under the pointer it lifts and glows, and its icon moves.
private struct WexApproveButton: View {
    let approved: Bool
    let action: () -> Void
    @State private var inside = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    private static let green = Color(losttyHex: 0x3FB27F)

    var body: some View {
        let lit = inside && enabled
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: approved ? "hammer.fill" : "checkmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(approved ? Color.black : lit ? Self.green : WexTheme.textPrimary)
                    .rotationEffect(.degrees(lit && approved && !still ? -20 : 0), anchor: .bottomLeading)
                    .scaleEffect(lit && !approved && !still ? 1.2 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.42), value: lit)
                Text(approved ? "Build" : "Approve").font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(approved ? Color.black : WexTheme.textPrimary)
            .padding(.horizontal, 15)
            .frame(height: 34)
            .background {
                Capsule().fill(approved ? Self.green : Color(losttyHex: 0x17151B).opacity(0.96))
                Capsule().fill(LinearGradient(colors: approved ? [.white.opacity(0.34), .white.opacity(0.06)]
                    : [Self.green.opacity(0.24), Self.green.opacity(0.10)], startPoint: .top, endPoint: .bottom))
                    .opacity(lit ? 1 : 0)
            }
            .overlay(Capsule().strokeBorder(approved ? Color.white.opacity(lit ? 0.35 : 0)
                : lit ? Self.green.opacity(0.75) : WexTheme.hairline, lineWidth: 1))
            .shadow(color: lit ? Self.green.opacity(approved ? 0.5 : 0.3) : .black.opacity(0.45), radius: lit ? 10 : 14, y: lit ? 3 : 6)
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(WexDesignPress())
        .offset(y: lit && !still ? -1.5 : 0)
        .onHover {
            inside = $0
            if $0, enabled { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        .backport.pointerStyle(enabled ? .link : nil)
        .help(approved ? "Ask the terminal that made this design to build the draft showing" : "Approve this design, so it can be built")
        .animation(.easeOut(duration: 0.16), value: inside)
    }
}

private struct WexDesignChoice: View {
    let title: String
    let color: Color
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(on ? WexTheme.textPrimary : WexTheme.textSecondary)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(on ? color.opacity(0.22) : Color.white.opacity(0.05)))
            .overlay(Capsule().strokeBorder(on ? color.opacity(0.7) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(WexDesignPress())
        .backport.pointerStyle(.link)
        .animation(.easeOut(duration: 0.12), value: on)
    }
}

private struct WexDesignPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
#endif
