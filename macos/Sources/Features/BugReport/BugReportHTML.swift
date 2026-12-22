#if os(macOS)
import Foundation

/// Generates a self-contained HTML report (`report.html`) that overlays every
/// clickable element's hit frame, recent clicks, and drag spots (worked vs
/// failed) onto the captured window screenshot.
enum BugReportHTML {
    private struct Payload: Codable {
        var metadata: BugCaptureMetadata
        var hitElements: [BugHitElement]
        var recorder: BugRecordSnapshot
    }

    static func render(
        metadata: BugCaptureMetadata,
        hitElements: [BugHitElement],
        recorder: BugRecordSnapshot,
        screenshotPNGData: Data?
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = Payload(metadata: metadata, hitElements: hitElements, recorder: recorder)
        let jsonData = try encoder.encode(payload)
        let rawJSON = String(decoding: jsonData, as: UTF8.self)
            .replacingOccurrences(of: "</script>", with: "<\\/script>")
            .replacingOccurrences(of: "<!--", with: "<\\!--")

        let imgSrc: String
        if let screenshotPNGData, !screenshotPNGData.isEmpty {
            imgSrc = "data:image/png;base64,\(screenshotPNGData.base64EncodedString())"
        } else {
            imgSrc = "screenshot.png"
        }

        let title = escapeHTML("UI Bug Report — \(metadata.windowTitle.isEmpty ? "Wex" : metadata.windowTitle)")
        return htmlTemplate
            .replacingOccurrences(of: "{{TITLE}}", with: title)
            .replacingOccurrences(of: "{{IMG_SRC}}", with: imgSrc)
            .replacingOccurrences(of: "{{DATA_JSON}}", with: rawJSON)
    }

    @discardableResult
    static func writeReport(
        to folderURL: URL,
        metadata: BugCaptureMetadata,
        hitElements: [BugHitElement],
        recorder: BugRecordSnapshot,
        screenshotPNGData: Data?
    ) throws -> URL {
        let html = try render(
            metadata: metadata,
            hitElements: hitElements,
            recorder: recorder,
            screenshotPNGData: screenshotPNGData
        )
        let url = folderURL.appendingPathComponent("report.html")
        try Data(html.utf8).write(to: url, options: .atomic)
        return url
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let htmlTemplate: String = """
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>{{TITLE}}</title>
    <style>
      :root {
        --bg: #0f1115;
        --panel: #161922;
        --panel-2: #1d2230;
        --border: #2a3142;
        --text: #e6eaf2;
        --muted: #93a0b8;
        --ax: #38bdf8;
        --view: #f59e0b;
        --mismatch: #ef4444;
        --click: #f43f5e;
        --sel: #22c55e;
        --fail: #ef4444;
        --pan: #60a5fa;
        --move: #c084fc;
      }
      * { box-sizing: border-box; }
      body {
        margin: 0;
        background: var(--bg);
        color: var(--text);
        font: 13px/1.45 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        display: grid;
        grid-template-rows: auto auto 1fr;
        height: 100vh;
        overflow: hidden;
      }
      header {
        display: flex;
        flex-wrap: wrap;
        gap: 12px;
        align-items: center;
        padding: 10px 14px;
        background: var(--panel);
        border-bottom: 1px solid var(--border);
      }
      header h1 {
        font-size: 14px;
        margin: 0;
        font-weight: 600;
      }
      .pills {
        display: flex;
        flex-wrap: wrap;
        gap: 8px;
        font-size: 12px;
      }
      .pill {
        background: var(--panel-2);
        border: 1px solid var(--border);
        border-radius: 6px;
        padding: 2px 8px;
        color: var(--muted);
      }
      .pill b { color: var(--text); font-weight: 600; }
      .pill.warn { border-color: rgba(239, 68, 68, 0.55); color: #fca5a5; }
      .pill.ok { border-color: rgba(34, 197, 94, 0.45); color: #86efac; }
      .toolbar {
        display: flex;
        flex-wrap: wrap;
        gap: 14px;
        align-items: center;
        padding: 8px 14px;
        background: var(--panel-2);
        border-bottom: 1px solid var(--border);
        font-size: 12px;
      }
      .toolbar label {
        display: inline-flex;
        align-items: center;
        gap: 5px;
        cursor: pointer;
        user-select: none;
      }
      .swatch {
        display: inline-block;
        width: 10px;
        height: 10px;
        border-radius: 2px;
      }
      .zoom-group {
        margin-left: auto;
        display: inline-flex;
        gap: 4px;
      }
      button.zbtn {
        background: var(--panel);
        color: var(--text);
        border: 1px solid var(--border);
        border-radius: 5px;
        padding: 3px 8px;
        font-size: 12px;
        cursor: pointer;
      }
      button.zbtn.active {
        background: #2563eb;
        border-color: #3b82f6;
      }
      main {
        display: grid;
        grid-template-columns: 1fr 370px;
        min-height: 0;
      }
      .stage-wrap {
        overflow: auto;
        padding: 16px;
        display: flex;
        align-items: flex-start;
        justify-content: flex-start;
        background: #0a0c10;
      }
      .stage {
        position: relative;
        display: inline-block;
        box-shadow: 0 12px 36px rgba(0, 0, 0, 0.65);
        border: 1px solid var(--border);
        transform-origin: top left;
      }
      .stage img {
        display: block;
        user-select: none;
        pointer-events: none;
      }
      .stage svg {
        position: absolute;
        inset: 0;
        width: 100%;
        height: 100%;
      }
      .hit-rect {
        fill: transparent;
        stroke-width: 1.25;
        cursor: pointer;
        vector-effect: non-scaling-stroke;
      }
      .hit-rect.ax { stroke: rgba(56, 189, 248, 0.72); }
      .hit-rect.view { stroke: rgba(245, 158, 11, 0.65); }
      .hit-rect.mismatch { stroke: var(--mismatch); stroke-dasharray: 4 3; stroke-width: 2; }
      .hit-rect:hover, .hit-rect.selected {
        fill: rgba(56, 189, 248, 0.18);
        stroke-width: 2.5;
      }
      .click-pin { cursor: pointer; }
      .drag-group { cursor: pointer; }
      aside {
        border-left: 1px solid var(--border);
        background: var(--panel);
        display: flex;
        flex-direction: column;
        min-height: 0;
      }
      .tabs {
        display: flex;
        border-bottom: 1px solid var(--border);
      }
      .tabs button {
        flex: 1;
        background: transparent;
        border: none;
        color: var(--muted);
        padding: 9px 6px;
        font-size: 12px;
        font-weight: 600;
        cursor: pointer;
        border-bottom: 2px solid transparent;
      }
      .tabs button.active {
        color: var(--text);
        border-bottom-color: var(--ax);
      }
      .panel-body {
        padding: 12px;
        overflow: auto;
        flex: 1;
      }
      .card {
        background: var(--panel-2);
        border: 1px solid var(--border);
        border-radius: 8px;
        padding: 10px;
        margin-bottom: 10px;
      }
      .card h3 {
        margin: 0 0 6px;
        font-size: 12px;
        color: var(--muted);
        text-transform: uppercase;
        letter-spacing: 0.04em;
      }
      .kv {
        display: grid;
        grid-template-columns: 112px 1fr;
        gap: 4px 8px;
        font-size: 12px;
      }
      .kv .k { color: var(--muted); }
      .kv .v { word-break: break-word; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 11.5px; }
      .list-row {
        padding: 7px 8px;
        border: 1px solid var(--border);
        border-radius: 6px;
        margin-bottom: 6px;
        background: var(--panel-2);
        cursor: pointer;
        font-size: 12px;
      }
      .list-row:hover, .list-row.selected {
        border-color: var(--ax);
        background: #232a3b;
      }
      .tag {
        display: inline-block;
        padding: 1px 6px;
        border-radius: 4px;
        font-size: 11px;
        font-weight: 600;
        margin-right: 4px;
      }
      .tag.sel { background: rgba(34, 197, 94, 0.2); color: #86efac; }
      .tag.nothing { background: rgba(239, 68, 68, 0.22); color: #fca5a5; }
      .tag.pan { background: rgba(96, 165, 250, 0.2); color: #93c5fd; }
      .tag.cardMove { background: rgba(192, 132, 252, 0.2); color: #d8b4fe; }
      .tag.click { background: rgba(244, 63, 94, 0.2); color: #fda4af; }
      .tag.key { background: rgba(148, 163, 184, 0.2); color: #cbd5e1; }
      .tag.focus { background: rgba(250, 204, 21, 0.2); color: #fde047; }
      .tag.gesture { background: rgba(45, 212, 191, 0.2); color: #99f6e4; }
      .tag.state { background: rgba(168, 85, 247, 0.22); color: #d8b4fe; }
      .tag.orphan { background: rgba(239, 68, 68, 0.28); color: #fecaca; border: 1px solid rgba(239, 68, 68, 0.6); }
      .timeline-box {
        background: #0b0d12;
        border: 1px solid var(--border);
        border-radius: 6px;
        padding: 8px;
        margin-bottom: 10px;
      }
      pre.terminal-out {
        margin: 0;
        padding: 8px;
        background: #0b0d12;
        border: 1px solid var(--border);
        border-radius: 6px;
        font: 11px/1.4 ui-monospace, SFMono-Regular, Menlo, monospace;
        white-space: pre-wrap;
        word-break: break-word;
        max-height: 260px;
        overflow: auto;
      }
    </style>
    </head>
    <body>
      <header>
        <h1 id="report-title">{{TITLE}}</h1>
        <div class="pills" id="summary-pills"></div>
      </header>
      <div class="toolbar">
        <label><input type="checkbox" id="toggle-ax" checked><span class="swatch" style="background:var(--ax)"></span>AX Hit Frames</label>
        <label><input type="checkbox" id="toggle-view" checked><span class="swatch" style="background:var(--view)"></span>View Tree</label>
        <label><input type="checkbox" id="toggle-mismatch"><span class="swatch" style="background:var(--mismatch)"></span>Mismatches Only</label>
        <label><input type="checkbox" id="toggle-clicks" checked><span class="swatch" style="background:var(--click)"></span>Clicks</label>
        <label><input type="checkbox" id="toggle-drags" checked><span class="swatch" style="background:var(--sel)"></span>Drags (✓ sel / ✗ fail)</label>
        <div class="zoom-group">
          <button class="zbtn active" data-zoom="fit">Fit</button>
          <button class="zbtn" data-zoom="1">100%</button>
          <button class="zbtn" data-zoom="1.5">150%</button>
          <button class="zbtn" data-zoom="2">200%</button>
        </div>
      </div>
      <main>
        <div class="stage-wrap" id="stage-wrap">
          <div class="stage" id="stage">
            <img id="shot" src="{{IMG_SRC}}" alt="Captured Wex window">
            <svg id="overlay" xmlns="http://www.w3.org/2000/svg"></svg>
          </div>
        </div>
        <aside>
          <div class="tabs">
            <button class="active" data-tab="inspector">Inspector</button>
            <button data-tab="clicks">Clicks &amp; Drags</button>
            <button data-tab="timeline">State Timeline</button>
            <button data-tab="log">30s Log</button>
          </div>
          <div class="panel-body" id="panel-body"></div>
        </aside>
      </main>
      <script type="application/json" id="bug-report-data">{{DATA_JSON}}</script>
      <script>
      (function () {
        const data = JSON.parse(document.getElementById("bug-report-data").textContent);
        const meta = data.metadata;
        const hits = data.hitElements || [];
        const entries = (data.recorder && data.recorder.entries) || [];
        const w = meta.windowFrame.width || 800;
        const h = meta.windowFrame.height || 600;

        const clicks = [];
        const drags = [];
        const states = [];
        const inputs = [];
        for (const entry of entries) {
          if (entry.kind && entry.kind.click && entry.kind.click._0) {
            const c = entry.kind.click._0;
            if (c.phase === "down") {
              clicks.push({ entry, c });
              inputs.push({ uptime: entry.uptime, kind: "click", label: `${c.button} click` });
            }
          } else if (entry.kind && entry.kind.drag && entry.kind.drag._0) {
            const d = entry.kind.drag._0;
            drags.push({ entry, d });
            inputs.push({ uptime: entry.uptime, kind: "drag", label: `drag:${d.outcome}` });
          } else if (entry.kind && entry.kind.key && entry.kind.key._0) {
            const ke = entry.kind.key._0;
            inputs.push({ uptime: entry.uptime, kind: "key", label: ke.keyName });
          } else if (entry.kind && entry.kind.gesture && entry.kind.gesture._0) {
            const g = entry.kind.gesture._0;
            inputs.push({ uptime: entry.uptime, kind: "gesture", label: g.gestureKind });
          } else if (entry.kind && entry.kind.state && entry.kind.state._0) {
            const s = entry.kind.state._0;
            const hasNearbyInput = inputs.some(inp => entry.uptime - inp.uptime >= -0.05 && entry.uptime - inp.uptime <= 0.25);
            states.push({ entry, s, orphan: !hasNearbyInput });
          }
        }

        const mismatches = hits.filter(x => x.hitTestMismatch === true);
        const selDrags = drags.filter(x => x.d.outcome === "selection");
        const failDrags = drags.filter(x => x.d.outcome === "nothing");
        const orphanStates = states.filter(x => x.orphan);

        const pills = document.getElementById("summary-pills");
        function addPill(label, value, cls) {
          const el = document.createElement("span");
          el.className = "pill" + (cls ? " " + cls : "");
          el.innerHTML = label + " <b>" + value + "</b>";
          pills.appendChild(el);
        }
        addPill("Window", `${Math.round(w)}×${Math.round(h)} pt`);
        addPill("Scale", `${meta.backingScaleFactor}×`);
        if (meta.canvasZoom != null) {
          addPill("Zoom", `${Math.round(meta.canvasZoom * 100)}% (mag ${Math.round((meta.canvasMagnification || 1) * 100)}%)`);
        }
        addPill("Hit Frames", `${hits.length}`, mismatches.length ? "warn" : "");
        if (mismatches.length) addPill("Mismatches", `${mismatches.length}`, "warn");
        addPill("Clicks", `${clicks.length}`);
        if (drags.length) {
          addPill("Drags", `${selDrags.length} ✓ sel / ${failDrags.length} ✗ fail`, failDrags.length ? "warn" : "ok");
        }
        if (states.length) {
          addPill("States", `${states.length}${orphanStates.length ? ` (${orphanStates.length} no-input)` : ""}`, orphanStates.length ? "warn" : "");
        }

        const stage = document.getElementById("stage");
        const shot = document.getElementById("shot");
        const svg = document.getElementById("overlay");
        shot.style.width = w + "px";
        shot.style.height = h + "px";
        svg.setAttribute("viewBox", `0 0 ${w} ${h}`);

        let currentTab = "inspector";
        let selectedItem = null;
        let zoomMode = "fit";

        function applyZoom() {
          const wrap = document.getElementById("stage-wrap");
          let scale = 1;
          if (zoomMode === "fit") {
            const availW = Math.max(200, wrap.clientWidth - 36);
            const availH = Math.max(200, wrap.clientHeight - 36);
            scale = Math.min(1, availW / w, availH / h);
          } else {
            scale = parseFloat(zoomMode) || 1;
          }
          stage.style.transform = `scale(${scale})`;
          stage.style.marginBottom = `${Math.max(0, h * (scale - 1))}px`;
          stage.style.marginRight = `${Math.max(0, w * (scale - 1))}px`;
        }
        window.addEventListener("resize", applyZoom);
        document.querySelectorAll("button.zbtn").forEach(btn => {
          btn.addEventListener("click", () => {
            document.querySelectorAll("button.zbtn").forEach(b => b.classList.remove("active"));
            btn.classList.add("active");
            zoomMode = btn.dataset.zoom;
            applyZoom();
          });
        });

        function svgEl(tag, attrs) {
          const el = document.createElementNS("http://www.w3.org/2000/svg", tag);
          for (const [k, v] of Object.entries(attrs || {})) el.setAttribute(k, String(v));
          return el;
        }

        function renderOverlay() {
          svg.innerHTML = "";
          const showAX = document.getElementById("toggle-ax").checked;
          const showView = document.getElementById("toggle-view").checked;
          const onlyMismatch = document.getElementById("toggle-mismatch").checked;
          const showClicks = document.getElementById("toggle-clicks").checked;
          const showDrags = document.getElementById("toggle-drags").checked;

          for (const item of hits) {
            if (onlyMismatch && !item.hitTestMismatch) continue;
            if (item.source === "accessibility" && !showAX) continue;
            if (item.source === "viewTree" && !showView) continue;
            const r = item.frameTopLeft;
            const cls = [
              "hit-rect",
              item.source === "accessibility" ? "ax" : "view",
              item.hitTestMismatch ? "mismatch" : "",
              selectedItem && selectedItem.type === "hit" && selectedItem.data.index === item.index ? "selected" : ""
            ].filter(Boolean).join(" ");
            const rect = svgEl("rect", {
              x: r.x, y: r.y, width: r.width, height: r.height, class: cls
            });
            const title = svgEl("title");
            title.textContent = `${item.source}: ${item.role}${item.label ? " — " + item.label : ""} (${item.viewKind})`;
            rect.appendChild(title);
            rect.addEventListener("click", (ev) => {
              ev.stopPropagation();
              selectedItem = { type: "hit", data: item };
              renderOverlay();
              renderPanel();
            });
            svg.appendChild(rect);
          }

          if (showDrags) {
            drags.forEach((item, idx) => {
              const d = item.d;
              const color = d.outcome === "selection" ? "#22c55e"
                : d.outcome === "nothing" ? "#ef4444"
                : d.outcome === "pan" ? "#60a5fa" : "#c084fc";
              const g = svgEl("g", { class: "drag-group" });
              const pts = (d.trailTopLeft && d.trailTopLeft.length >= 2)
                ? d.trailTopLeft.map(p => `${p.x},${p.y}`).join(" ")
                : `${d.startTopLeftPoint.x},${d.startTopLeftPoint.y} ${d.endTopLeftPoint.x},${d.endTopLeftPoint.y}`;
              g.appendChild(svgEl("polyline", {
                points: pts,
                fill: "none",
                stroke: color,
                "stroke-width": 2.5,
                "stroke-dasharray": d.outcome === "nothing" ? "5 3" : ""
              }));
              g.appendChild(svgEl("circle", {
                cx: d.startTopLeftPoint.x,
                cy: d.startTopLeftPoint.y,
                r: 6,
                fill: color,
                stroke: "#0f1115",
                "stroke-width": 1.5
              }));
              g.appendChild(svgEl("circle", {
                cx: d.endTopLeftPoint.x,
                cy: d.endTopLeftPoint.y,
                r: 3.5,
                fill: "#ffffff",
                stroke: color,
                "stroke-width": 2
              }));
              const label = svgEl("text", {
                x: d.startTopLeftPoint.x + 8,
                y: d.startTopLeftPoint.y - 6,
                fill: color,
                "font-size": "11",
                "font-weight": "700"
              });
              label.textContent = `D${idx + 1} ${d.outcome === "selection" ? "✓" : d.outcome === "nothing" ? "✗" : d.outcome}`;
              g.appendChild(label);
              g.addEventListener("click", (ev) => {
                ev.stopPropagation();
                selectedItem = { type: "drag", data: item, idx };
                renderOverlay();
                renderPanel();
              });
              svg.appendChild(g);
            });
          }

          if (showClicks) {
            clicks.forEach((item, idx) => {
              const p = item.c.windowTopLeftPoint;
              const g = svgEl("g", { class: "click-pin" });
              g.appendChild(svgEl("circle", {
                cx: p.x, cy: p.y, r: 9,
                fill: "rgba(244, 63, 94, 0.22)",
                stroke: "#f43f5e",
                "stroke-width": 1.8
              }));
              g.appendChild(svgEl("circle", { cx: p.x, cy: p.y, r: 2.5, fill: "#f43f5e" }));
              const text = svgEl("text", {
                x: p.x + 11, y: p.y + 4,
                fill: "#fda4af",
                "font-size": "11",
                "font-weight": "700"
              });
              text.textContent = `#${idx + 1}`;
              g.appendChild(text);
              g.addEventListener("click", (ev) => {
                ev.stopPropagation();
                selectedItem = { type: "click", data: item, idx };
                renderOverlay();
                renderPanel();
              });
              svg.appendChild(g);
            });
          }
        }

        function kvRow(k, v) {
          return `<div class="k">${k}</div><div class="v">${escapeText(v == null ? "—" : String(v))}</div>`;
        }
        function escapeText(s) {
          return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        }
        function fmtRect(r) {
          if (!r) return "—";
          return `x:${r.x.toFixed(1)} y:${r.y.toFixed(1)} w:${r.width.toFixed(1)} h:${r.height.toFixed(1)}`;
        }
        function relTime(entry) {
          const dt = entry.uptime - (data.recorder.uptime || entry.uptime);
          return `${dt.toFixed(2)}s`;
        }

        function renderPanel() {
          const body = document.getElementById("panel-body");
          if (currentTab === "inspector") {
            let html = "";
            if (selectedItem && selectedItem.type === "hit") {
              const it = selectedItem.data;
              html += `<div class="card"><h3>Selected Hit Frame (${it.source})</h3><div class="kv">
                ${kvRow("Role", it.role)}
                ${kvRow("Label", it.label)}
                ${kvRow("Identifier", it.identifier)}
                ${kvRow("View Kind", it.viewKind)}
                ${kvRow("Class", it.className)}
                ${kvRow("Frame (top-left)", fmtRect(it.frameTopLeft))}
                ${kvRow("Center Hit View", it.centerHitClassName)}
                ${kvRow("Center Hit Kind", it.centerHitViewKind)}
                ${kvRow("Hit Mismatch", it.hitTestMismatch == null ? "n/a" : String(it.hitTestMismatch))}
                ${kvRow("Actions", (it.actions || []).join(", ") || "—")}
              </div></div>`;
            } else if (selectedItem && selectedItem.type === "click") {
              const { entry, c } = selectedItem.data;
              html += `<div class="card"><h3>Click #${selectedItem.idx + 1} (${relTime(entry)})</h3><div class="kv">
                ${kvRow("Button", `${c.button} (count ${c.clickCount})`)}
                ${kvRow("Window (top-left)", `${c.windowTopLeftPoint.x.toFixed(1)}, ${c.windowTopLeftPoint.y.toFixed(1)}`)}
                ${kvRow("Screen", `${c.screenPoint.x.toFixed(1)}, ${c.screenPoint.y.toFixed(1)}`)}
                ${kvRow("Modifiers", (c.modifiers || []).join("+") || "none")}
                ${kvRow("Hit View Kind", c.hitView && c.hitView.viewKind)}
                ${kvRow("Hit View Class", c.hitView && c.hitView.className)}
                ${kvRow("Hit Label", c.hitView && c.hitView.accessibilityLabel)}
                ${kvRow("Hit Frame", fmtRect(c.hitView && c.hitView.frameTopLeft))}
                ${kvRow("Ancestors", c.hitView && c.hitView.ancestors ? c.hitView.ancestors.join(" → ") : "—")}
              </div></div>`;
            } else if (selectedItem && selectedItem.type === "drag") {
              const { entry, d } = selectedItem.data;
              html += `<div class="card"><h3>Drag D${selectedItem.idx + 1} (${relTime(entry)})</h3><div class="kv">
                ${kvRow("Outcome", d.outcome)}
                ${kvRow("Start View Kind", d.startHitView && d.startHitView.viewKind)}
                ${kvRow("Start Class", d.startHitView && d.startHitView.className)}
                ${kvRow("Start (top-left)", `${d.startTopLeftPoint.x.toFixed(1)}, ${d.startTopLeftPoint.y.toFixed(1)}`)}
                ${kvRow("End (top-left)", `${d.endTopLeftPoint.x.toFixed(1)}, ${d.endTopLeftPoint.y.toFixed(1)}`)}
                ${kvRow("Distance", `${d.distance.toFixed(1)} pt in ${(d.duration * 1000).toFixed(0)} ms`)}
                ${kvRow("Selection", `${d.hadSelectionBefore} → ${d.hasSelectionAfter}`)}
                ${kvRow("Ancestors", d.startHitView && d.startHitView.ancestors ? d.startHitView.ancestors.join(" → ") : "—")}
              </div></div>`;
            } else {
              html += `<div class="card"><h3>Tip</h3><div style="color:var(--muted);font-size:12px;">Click any outline, click pin, or drag trail on the screenshot to inspect its coordinates and hit view.</div></div>`;
            }

            html += `<div class="card"><h3>Window &amp; Zoom Context</h3><div class="kv">
              ${kvRow("Captured", meta.capturedAtISO8601)}
              ${kvRow("Screen", meta.screenName)}
              ${kvRow("Backing Scale", `${meta.backingScaleFactor}×`)}
              ${kvRow("Canvas Zoom", meta.canvasZoom != null ? meta.canvasZoom.toFixed(4) : "n/a")}
              ${kvRow("Magnification", meta.canvasMagnification != null ? meta.canvasMagnification.toFixed(4) : "n/a")}
              ${kvRow("Window Frame", fmtRect(meta.windowFrame))}
              ${kvRow("Snapshot Saved", String(meta.hasWindowSnapshot))}
            </div></div>`;

            if (data.recorder && data.recorder.focusedPaneOutput) {
              const out = data.recorder.focusedPaneOutput;
              html += `<div class="card"><h3>Focused Pane Output</h3>
                <div style="color:var(--muted);font-size:11px;margin-bottom:6px;">${escapeText(out.title || out.surfaceID || "")}</div>
                <pre class="terminal-out">${escapeText(out.text)}</pre>
              </div>`;
            }
            body.innerHTML = html;
          } else if (currentTab === "clicks") {
            let html = `<div class="card"><h3>Terminal Drag Spots</h3>
              <div style="font-size:12px;color:var(--muted);">
                <span class="tag sel">✓ selection: ${selDrags.length}</span>
                <span class="tag nothing">✗ nothing: ${failDrags.length}</span>
              </div></div>`;
            drags.forEach((item, idx) => {
              const d = item.d;
              const vk = (d.startHitView && d.startHitView.viewKind) || "other";
              html += `<div class="list-row" data-pick-drag="${idx}">
                <span class="tag ${d.outcome === "selection" ? "sel" : d.outcome}">${d.outcome}</span>
                <b>D${idx + 1}</b> ${vk} @ (${Math.round(d.startTopLeftPoint.x)}, ${Math.round(d.startTopLeftPoint.y)}) → ${Math.round(d.distance)}pt
              </div>`;
            });
            clicks.forEach((item, idx) => {
              const c = item.c;
              const vk = (c.hitView && c.hitView.viewKind) || "other";
              const cls = (c.hitView && c.hitView.className) || "unknown";
              html += `<div class="list-row" data-pick-click="${idx}">
                <span class="tag click">#${idx + 1}</span>
                <b>${vk}</b> ${escapeText(cls)} @ (${Math.round(c.windowTopLeftPoint.x)}, ${Math.round(c.windowTopLeftPoint.y)})
              </div>`;
            });
            body.innerHTML = html;
            body.querySelectorAll("[data-pick-drag]").forEach(el => {
              el.addEventListener("click", () => {
                const idx = parseInt(el.dataset.pickDrag, 10);
                selectedItem = { type: "drag", data: drags[idx], idx };
                currentTab = "inspector";
                syncTabs();
                renderOverlay();
                renderPanel();
              });
            });
            body.querySelectorAll("[data-pick-click]").forEach(el => {
              el.addEventListener("click", () => {
                const idx = parseInt(el.dataset.pickClick, 10);
                selectedItem = { type: "click", data: clicks[idx], idx };
                currentTab = "inspector";
                syncTabs();
                renderOverlay();
                renderPanel();
              });
            });
          } else if (currentTab === "timeline") {
            const endT = data.recorder.uptime || (entries.length ? entries[entries.length - 1].uptime : 30);
            const startT = Math.max(0, endT - (data.recorder.windowSeconds || 30));
            const span = Math.max(0.1, endT - startT);
            const xOf = (t) => 12 + ((t - startT) / span) * 316;

            let svgItems = `
              <line x1="12" y1="26" x2="328" y2="26" stroke="#2a3142" stroke-width="1"/>
              <line x1="12" y1="64" x2="328" y2="64" stroke="#2a3142" stroke-width="1"/>
              <text x="12" y="13" fill="#93a0b8" font-size="10">Owner Inputs (${inputs.length})</text>
              <text x="12" y="51" fill="#93a0b8" font-size="10">State Changes (${states.length}, ${orphanStates.length} without input)</text>
            `;
            for (const inp of inputs) {
              const x = xOf(inp.uptime).toFixed(1);
              const c = inp.kind === "click" ? "#f43f5e" : inp.kind === "drag" ? "#22c55e" : inp.kind === "gesture" ? "#2dd4bf" : "#94a3b8";
              svgItems += `<circle cx="${x}" cy="26" r="4" fill="${c}"><title>${escapeText(inp.label)}</title></circle>`;
            }
            for (const st of states) {
              const x = xOf(st.entry.uptime).toFixed(1);
              const c = st.orphan ? "#ef4444" : "#c084fc";
              if (st.orphan) {
                svgItems += `<line x1="${x}" y1="26" x2="${x}" y2="64" stroke="rgba(239,68,68,0.45)" stroke-dasharray="2 2"/>`;
              }
              svgItems += `<circle cx="${x}" cy="64" r="${st.orphan ? 5.5 : 4.5}" fill="${c}" stroke="${st.orphan ? "#fecaca" : "#0b0d12"}" stroke-width="1.5"><title>${escapeText(`${st.s.feature}.${st.s.key}: ${st.s.oldState} → ${st.s.newState} (${st.s.cause})`)}</title></circle>`;
            }

            let html = `<div class="timeline-box"><svg viewBox="0 0 340 82" width="100%" height="82">${svgItems}</svg></div>`;
            for (const st of [...states].reverse()) {
              const s = st.s;
              html += `<div class="list-row">
                <span class="tag state">${escapeText(s.cause)}</span>
                ${st.orphan ? `<span class="tag orphan">NO INPUT</span>` : ""}
                <span style="color:var(--muted);margin-right:6px;">${relTime(st.entry)}</span>
                <b>${escapeText(s.feature)}.${escapeText(s.key)}</b>: ${escapeText(s.oldState)} → ${escapeText(s.newState)}
                ${s.detail ? `<div style="color:var(--muted);font-size:11px;margin-top:2px;">${escapeText(s.detail)}</div>` : ""}
              </div>`;
            }
            body.innerHTML = html || `<div style="color:var(--muted);">No state changes recorded.</div>`;
          } else {
            let html = "";
            for (const entry of [...entries].reverse()) {
              const k = entry.kind || {};
              let tag = "key", summary = "";
              if (k.click && k.click._0) {
                const c = k.click._0;
                tag = "click";
                summary = `${c.button} ${c.phase} (${Math.round(c.windowTopLeftPoint.x)},${Math.round(c.windowTopLeftPoint.y)}) → ${(c.hitView && c.hitView.viewKind) || "?"}`;
              } else if (k.drag && k.drag._0) {
                const d = k.drag._0;
                tag = d.outcome === "selection" ? "sel" : d.outcome;
                summary = `drag ${d.outcome} from ${(d.startHitView && d.startHitView.viewKind) || "?"} (${Math.round(d.distance)}pt)`;
              } else if (k.gesture && k.gesture._0) {
                const g = k.gesture._0;
                tag = "gesture";
                summary = `${g.gestureKind} (${g.phase}) dx:${g.deltaX.toFixed(1)} dy:${g.deltaY.toFixed(1)} mag:${g.magnification.toFixed(3)}`;
              } else if (k.key && k.key._0) {
                const ke = k.key._0;
                tag = "key";
                summary = `${(ke.modifiers || []).concat([ke.keyName]).join("+")}`;
              } else if (k.focus && k.focus._0) {
                const f = k.focus._0;
                tag = "focus";
                summary = `${f.kind} ${f.windowTitle || f.targetDescription || ""}`;
              } else if (k.output && k.output._0) {
                const o = k.output._0;
                tag = "key";
                summary = `output (${o.text.length} chars) ${o.title || ""}`;
              } else if (k.state && k.state._0) {
                const s = k.state._0;
                tag = "state";
                summary = `${s.feature}.${s.key}: ${s.oldState} → ${s.newState} (${s.cause}${s.detail ? ": " + s.detail : ""})`;
              }
              html += `<div class="list-row"><span class="tag ${tag}">${tag}</span><span style="color:var(--muted);margin-right:6px;">${relTime(entry)}</span>${escapeText(summary)}</div>`;
            }
            body.innerHTML = html || `<div style="color:var(--muted);">No events recorded.</div>`;
          }
        }

        function syncTabs() {
          document.querySelectorAll(".tabs button").forEach(b => {
            b.classList.toggle("active", b.dataset.tab === currentTab);
          });
        }
        document.querySelectorAll(".tabs button").forEach(btn => {
          btn.addEventListener("click", () => {
            currentTab = btn.dataset.tab;
            syncTabs();
            renderPanel();
          });
        });
        ["toggle-ax", "toggle-view", "toggle-mismatch", "toggle-clicks", "toggle-drags"].forEach(id => {
          document.getElementById(id).addEventListener("change", renderOverlay);
        });

        applyZoom();
        renderOverlay();
        renderPanel();
      })();
      </script>
    </body>
    </html>
    """
}
#endif
